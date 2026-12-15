package com.droidbridge.android.network

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress

/**
 * Validates that endpoints are literal local-network IP addresses (never internet/public hosts or hostnames).
 * Preserves IPv6 link-local scope IDs (e.g., fe80::1%wlan0).
 */
object LocalNetworkValidator {

    private val IPV4_LITERAL_REGEX =
        Regex("^((25[0-5]|2[0-4]\\d|1\\d\\d|[1-9]?\\d)\\.){3}(25[0-5]|2[0-4]\\d|1\\d\\d|[1-9]?\\d)$")

    fun isValidLocalLiteralIp(host: String, allowLoopbackForTest: Boolean = false): Boolean {
        val trimmed = host.trim()
        if (trimmed.isEmpty()) return false

        val isLiteralIpv4 = IPV4_LITERAL_REGEX.matches(trimmed)
        val isLiteralIpv6 = trimmed.contains(':') && !trimmed.any { it.isWhitespace() }
        if (!isLiteralIpv4 && !isLiteralIpv6) {
            return false // Reject DNS hostnames
        }

        val addressPart = if (isLiteralIpv6 && trimmed.contains('%')) {
            val scope = trimmed.substringAfter('%')
            if (scope.isEmpty() || scope.any { it.isWhitespace() || it == '/' }) return false
            trimmed.substringBefore('%')
        } else {
            trimmed
        }

        val addr = runCatching { InetAddress.getByName(addressPart) }.getOrNull() ?: return false
        return isPermittedLocalAddress(addr, allowLoopbackForTest)
    }

    fun isPermittedLocalAddress(
        address: InetAddress,
        allowLoopbackForTest: Boolean = false,
    ): Boolean {
        if (address.isMulticastAddress || address.isAnyLocalAddress) return false
        if (address.isLoopbackAddress) return allowLoopbackForTest

        return when (address) {
            is Inet4Address -> address.isSiteLocalAddress || address.isLinkLocalAddress
            is Inet6Address -> {
                if (address.isLinkLocalAddress) return true
                // Unique Local Addresses (ULA): fc00::/7
                val firstByte = address.address[0].toInt() and 0xFF
                (firstByte and 0xFE) == 0xFC
            }
            else -> false
        }
    }

    /**
     * Formats a literal host for URL usage, bracketing IPv6 addresses and preserving %scope if present.
     */
    fun formatUrlHost(host: String): String {
        val clean = host.trim()
        return if (clean.contains(':') && !clean.startsWith("[")) {
            "[$clean]"
        } else {
            clean
        }
    }

    /**
     * Formats a literal host for OkHttp [okhttp3.HttpUrl], bracketing IPv6 addresses and
     * stripping any `%scope` zone ID (which OkHttp's URL parser rejects).
     */
    fun formatUrlHostWithoutScope(host: String): String {
        val clean = host.trim().removePrefix("[").removeSuffix("]")
        val withoutScope = if (clean.contains(':')) clean.substringBefore('%') else clean
        return if (withoutScope.contains(':')) "[$withoutScope]" else withoutScope
    }
}
