package com.droidbridge.android.network.protocol

/**
 * Validates relative path segments per DroidBridge Phase 3 Protocol v1.1 §3.1:
 * - Maximum depth 32 segments
 * - Rejects empty segments, ".", "..", NUL, "/", "\", and control characters (< 0x20)
 */
object RemotePathValidator {
    const val MAX_DEPTH = 32

    fun validateSegments(segments: List<String>): List<String> {
        if (segments.size > MAX_DEPTH) {
            throw ProtocolValidationException("Path exceeds maximum depth of $MAX_DEPTH")
        }
        segments.forEach { segment ->
            if (!isValidSegment(segment)) {
                throw ProtocolValidationException("Invalid path segment")
            }
        }
        return segments
    }

    fun parseQueryPath(rawPath: String?): List<String> {
        if (rawPath.isNullOrEmpty()) return emptyList()
        if (rawPath.startsWith("/") || rawPath.endsWith("/")) {
            throw ProtocolValidationException("Path must be relative without leading or trailing slashes")
        }
        return validateSegments(rawPath.split('/'))
    }

    fun encodeQueryPath(segments: List<String>): String =
        validateSegments(segments).joinToString("/")

    fun isValidSegment(segment: String): Boolean {
        if (segment.isEmpty() || segment == "." || segment == "..") return false
        for (ch in segment) {
            if (ch == '\u0000' || ch == '/' || ch == '\\' || ch.code < 0x20) {
                return false
            }
        }
        return true
    }
}
