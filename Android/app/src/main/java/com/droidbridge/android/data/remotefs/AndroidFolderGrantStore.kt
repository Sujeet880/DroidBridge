package com.droidbridge.android.data.remotefs

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import com.droidbridge.android.network.protocol.RemoteGrantDto
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID

@Serializable
data class AndroidFolderGrant(
    val grantId: String,
    val pairId: String,
    val treeUri: String,
    val name: String,
    val access: String = ACCESS_READ_ONLY,
    val allowDelete: Boolean = false,
    val createdAtEpochMs: Long,
    val scope: String = SCOPE_SELECTED_FOLDER,
) {
    fun toDto(): RemoteGrantDto = RemoteGrantDto(
        grantId = grantId,
        name = name,
        access = access,
        allowDelete = access == ACCESS_READ_WRITE && allowDelete,
        createdAtEpochMs = createdAtEpochMs,
        scope = normalizeScope(scope),
    )

    companion object {
        const val ACCESS_READ_ONLY = "read_only"
        const val ACCESS_READ_WRITE = "read_write"
        const val SCOPE_SELECTED_FOLDER = "selected_folder"
        const val SCOPE_SHARED_STORAGE = "shared_storage"

        fun normalizeScope(raw: String?): String =
            if (raw == SCOPE_SHARED_STORAGE) SCOPE_SHARED_STORAGE else SCOPE_SELECTED_FOLDER
    }
}

/**
 * Persistent store of user-authorized Android SAF folder grants, strictly scoped by pairId.
 * Default access is [AndroidFolderGrant.ACCESS_READ_ONLY].
 */
class AndroidFolderGrantStore(
    private val file: File,
    private val contentResolver: ContentResolver? = null,
) {
    private val json = Json { ignoreUnknownKeys = true }
    private val lock = Any()
    private val _grants = MutableStateFlow<List<AndroidFolderGrant>>(loadFromDisk())
    val grants: StateFlow<List<AndroidFolderGrant>> = _grants.asStateFlow()

    fun grantsForPair(pairId: String): List<AndroidFolderGrant> = synchronized(lock) {
        _grants.value.filter { it.pairId.equals(pairId, ignoreCase = true) }
    }

    fun findGrantForPair(pairId: String, grantId: String): AndroidFolderGrant? = synchronized(lock) {
        _grants.value.firstOrNull {
            it.pairId.equals(pairId, ignoreCase = true) &&
                it.grantId.equals(grantId, ignoreCase = true)
        }
    }

    fun addGrant(
        pairId: String,
        treeUri: Uri,
        displayName: String? = null,
        access: String = AndroidFolderGrant.ACCESS_READ_ONLY,
    ): AndroidFolderGrant {
        val normalizedAccess = if (access == AndroidFolderGrant.ACCESS_READ_WRITE) {
            AndroidFolderGrant.ACCESS_READ_WRITE
        } else {
            AndroidFolderGrant.ACCESS_READ_ONLY
        }
        takePersistablePermission(treeUri, normalizedAccess)
        val resolvedName = displayName?.takeIf { it.isNotBlank() } ?: resolveTreeDisplayName(treeUri)
        return addGrantByUriString(
            pairId = pairId,
            treeUriString = treeUri.toString(),
            displayName = resolvedName,
            access = normalizedAccess,
        )
    }

    fun addSharedStorageGrant(
        pairId: String,
        access: String = AndroidFolderGrant.ACCESS_READ_ONLY,
    ): AndroidFolderGrant = addGrantByUriString(
        pairId = pairId,
        treeUriString = SHARED_STORAGE_URI,
        displayName = "Phone Shared Storage",
        access = access,
        scope = AndroidFolderGrant.SCOPE_SHARED_STORAGE,
    )

    fun addGrantByUriString(
        pairId: String,
        treeUriString: String,
        displayName: String = "Shared Folder",
        access: String = AndroidFolderGrant.ACCESS_READ_ONLY,
        scope: String = AndroidFolderGrant.SCOPE_SELECTED_FOLDER,
    ): AndroidFolderGrant {
        val normalizedAccess = if (access == AndroidFolderGrant.ACCESS_READ_WRITE) {
            AndroidFolderGrant.ACCESS_READ_WRITE
        } else {
            AndroidFolderGrant.ACCESS_READ_ONLY
        }
        val resolvedName = displayName.ifBlank { "Shared Folder" }
        return synchronized(lock) {
            val existing = _grants.value.firstOrNull {
                it.pairId.equals(pairId, ignoreCase = true) && it.treeUri == treeUriString
            }
            val normalizedScope = AndroidFolderGrant.normalizeScope(scope)
            if (existing != null) {
                val updated = existing.copy(
                    name = resolvedName,
                    access = normalizedAccess,
                    scope = normalizedScope,
                )
                val next = _grants.value.map { if (it.grantId == existing.grantId) updated else it }
                persist(next)
                updated
            } else {
                val created = AndroidFolderGrant(
                    grantId = UUID.randomUUID().toString(),
                    pairId = pairId,
                    treeUri = treeUriString,
                    name = resolvedName,
                    access = normalizedAccess,
                    createdAtEpochMs = System.currentTimeMillis(),
                    scope = normalizedScope,
                )
                persist(_grants.value + created)
                created
            }
        }
    }

    fun setGrantAccess(grantId: String, access: String): AndroidFolderGrant? {
        val normalizedAccess = if (access == AndroidFolderGrant.ACCESS_READ_WRITE) {
            AndroidFolderGrant.ACCESS_READ_WRITE
        } else {
            AndroidFolderGrant.ACCESS_READ_ONLY
        }
        return synchronized(lock) {
            val target = _grants.value.firstOrNull { it.grantId.equals(grantId, ignoreCase = true) }
                ?: return null
            if (contentResolver != null) {
                runCatching { takePersistablePermission(Uri.parse(target.treeUri), normalizedAccess) }
            }
            val updated = target.copy(
                access = normalizedAccess,
                allowDelete = if (normalizedAccess == AndroidFolderGrant.ACCESS_READ_WRITE) target.allowDelete else false,
            )
            persist(_grants.value.map { if (it.grantId == target.grantId) updated else it })
            updated
        }
    }

    fun setGrantAllowDelete(grantId: String, allowDelete: Boolean): AndroidFolderGrant? = synchronized(lock) {
        val target = _grants.value.firstOrNull { it.grantId.equals(grantId, ignoreCase = true) }
            ?: return@synchronized null
        if (target.access != AndroidFolderGrant.ACCESS_READ_WRITE && allowDelete) {
            return@synchronized target
        }
        val updated = target.copy(allowDelete = allowDelete)
        persist(_grants.value.map { if (it.grantId == target.grantId) updated else it })
        updated
    }

    fun revokeGrant(grantId: String): AndroidFolderGrant? {
        var removed: AndroidFolderGrant? = null
        var releaseUri: String? = null
        synchronized(lock) {
            val current = _grants.value
            removed = current.firstOrNull { it.grantId.equals(grantId, ignoreCase = true) } ?: return null
            val remaining = current.filterNot { it.grantId.equals(grantId, ignoreCase = true) }
            persist(remaining)
            val uriStr = removed!!.treeUri
            if (remaining.none { it.treeUri == uriStr }) {
                releaseUri = uriStr
            }
        }
        if (contentResolver != null) {
            releaseUri?.let { releasePersistablePermission(Uri.parse(it)) }
        }
        return removed
    }

    fun revokeAllForPair(pairId: String): List<AndroidFolderGrant> {
        var removed: List<AndroidFolderGrant> = emptyList()
        val urisToRelease = mutableListOf<String>()
        synchronized(lock) {
            val current = _grants.value
            removed = current.filter { it.pairId.equals(pairId, ignoreCase = true) }
            if (removed.isEmpty()) return emptyList()
            val remaining = current.filterNot { it.pairId.equals(pairId, ignoreCase = true) }
            persist(remaining)
            removed.map { it.treeUri }.distinct().forEach { uriStr ->
                if (remaining.none { it.treeUri == uriStr }) {
                    urisToRelease += uriStr
                }
            }
        }
        if (contentResolver != null) {
            urisToRelease.forEach { releasePersistablePermission(Uri.parse(it)) }
        }
        return removed
    }

    private fun takePersistablePermission(treeUri: Uri, access: String) {
        val resolver = contentResolver ?: return
        val fullFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        val attempted = runCatching { resolver.takePersistableUriPermission(treeUri, fullFlags) }
        if (attempted.isFailure || access == AndroidFolderGrant.ACCESS_READ_ONLY) {
            runCatching { resolver.takePersistableUriPermission(treeUri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        }
    }

    private fun releasePersistablePermission(treeUri: Uri) {
        val resolver = contentResolver ?: return
        runCatching {
            resolver.releasePersistableUriPermission(
                treeUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        }
    }

    private fun resolveTreeDisplayName(treeUri: Uri): String {
        val resolver = contentResolver
        if (resolver != null) {
            runCatching {
                val docId = DocumentsContract.getTreeDocumentId(treeUri)
                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                resolver.query(
                    docUri,
                    arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                        if (idx >= 0) {
                            val name = cursor.getString(idx)
                            if (!name.isNullOrBlank()) return name
                        }
                    }
                }
            }
        }
        return treeUri.lastPathSegment?.substringAfterLast(':')?.ifBlank { null } ?: "Shared Folder"
    }

    private fun loadFromDisk(): List<AndroidFolderGrant> {
        if (!file.exists()) return emptyList()
        return runCatching {
            json.decodeFromString<List<AndroidFolderGrant>>(file.readText())
        }.getOrDefault(emptyList())
    }

    private fun persist(list: List<AndroidFolderGrant>) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(list))
        if (!tmp.renameTo(file)) {
            file.writeText(json.encodeToString(list))
            tmp.delete()
        }
        _grants.value = list
    }

    companion object {
        const val SHARED_STORAGE_URI = "droidbridge://shared_storage/root"
    }
}
