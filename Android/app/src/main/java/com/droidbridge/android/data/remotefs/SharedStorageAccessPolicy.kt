package com.droidbridge.android.data.remotefs

import android.os.Build
import android.os.Environment
import com.droidbridge.android.BuildConfig
import java.io.File
import java.nio.file.Files

/**
 * Enforces mandatory Phase 4 Full Shared Storage (shared_storage) authorization
 * and path-containment exclusions.
 *
 * OS permission alone never grants remote access: an explicit per-pair grant
 * in [AndroidFolderGrantStore] is always required.
 */
object SharedStorageAccessPolicy {

    private val EXCLUDED_TOP_SEGMENTS = setOf(
        "system",
        "proc",
        "sys",
        "dev",
        "data",
        "lost+found",
        ".android_secure",
    )

    private val EXCLUDED_ANDROID_SUBDIRS = setOf("data", "obb")

    private val EXCLUDED_SECRET_NAMES = setOf(
        ".ssh",
        ".gnupg",
        ".keystore",
        "id_rsa",
        "id_ed25519",
    )

    fun isSharedStorageOptInSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && BuildConfig.ALLOW_SHARED_STORAGE_OPT_IN

    fun hasSystemAllFilesAccess(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && Environment.isExternalStorageManager()

    fun isExcludedRelativePath(segments: List<String>): Boolean {
        if (segments.isEmpty()) return false
        val normalized = segments.map { it.trim() }
        if (normalized.any { it.isEmpty() || it == "." || it == ".." || it.contains('/') || it.contains('\\') }) {
            return true
        }
        val firstLower = normalized[0].lowercase()
        if (firstLower in EXCLUDED_TOP_SEGMENTS) return true
        if (firstLower == "android" && normalized.size >= 2 && normalized[1].lowercase() in EXCLUDED_ANDROID_SUBDIRS) {
            return true
        }
        if (normalized.any { it.lowercase() in EXCLUDED_SECRET_NAMES }) return true
        return false
    }

    /**
     * Resolves [segments] strictly inside [root] while rejecting symlinks, special files,
     * excluded Android/system paths, and canonical path escapes.
     */
    fun resolveSafeDescendant(root: File, segments: List<String>): File? {
        if (isExcludedRelativePath(segments)) return null
        val canonicalRoot = runCatching { root.canonicalFile }.getOrNull() ?: return null
        if (!canonicalRoot.exists() || !canonicalRoot.isDirectory) return null
        if (runCatching { Files.isSymbolicLink(canonicalRoot.toPath()) }.getOrDefault(true)) return null

        var current = canonicalRoot
        for (segment in segments) {
            val next = File(current, segment)
            if (runCatching { Files.isSymbolicLink(next.toPath()) }.getOrDefault(true)) {
                return null
            }
            val canonicalNext = runCatching { next.canonicalFile }.getOrNull() ?: return null
            if (!isStrictDescendantOrSelf(canonicalRoot, canonicalNext)) {
                return null
            }
            current = canonicalNext
        }

        if (!current.exists()) return null
        val path = current.toPath()
        if (Files.isSymbolicLink(path)) return null
        if (!Files.isRegularFile(path) && !Files.isDirectory(path)) return null
        return current
    }

    internal fun isStrictDescendantOrSelf(root: File, target: File): Boolean {
        val rootPath = root.toPath().normalize()
        val targetPath = target.toPath().normalize()
        return targetPath.startsWith(rootPath)
    }
}
