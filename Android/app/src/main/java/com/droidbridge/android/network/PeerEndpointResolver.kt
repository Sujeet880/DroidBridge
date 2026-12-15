package com.droidbridge.android.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import com.droidbridge.android.network.discovery.DiscoveredMacEndpoint
import com.droidbridge.android.network.protocol.QrPairingPayload
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.NetworkInterface
import javax.net.SocketFactory

data class LocalNetworkContext(
    val socketFactory: SocketFactory? = null,
    val interfaceName: String? = null,
    val ipv4Subnets: List<Pair<ByteArray, Int>> = emptyList(),
)

data class EndpointCandidate(
    val host: String,
    val port: Int,
)

/**
 * Peer-scoped local-network endpoint resolver and socket address helper.
 * - Matches discovery records strictly by persistent `macId`, never display name.
 * - Prefers directly connected local IPv4 subnets, then other local IPv4, IPv6 ULA, and scoped IPv6 link-local.
 * - Preserves/attaches `NetworkInterface` scope for IPv6 link-local addresses and provides per-request
 *   Wi-Fi `SocketFactory` binding without globally binding the process.
 */
object PeerEndpointResolver {

    const val MAX_CANDIDATES = 4

    fun captureLocalNetworkContext(context: Context): LocalNetworkContext {
        val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return LocalNetworkContext()

        val candidateNetworks = cm.allNetworks.filter { network ->
            val caps = cm.getNetworkCapabilities(network) ?: return@filter false
            val isLocalTransport = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            isLocalTransport && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
        }

        // Prefer Wi-Fi over Ethernet if both exist
        val chosen = candidateNetworks.firstOrNull { network ->
            cm.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        } ?: candidateNetworks.firstOrNull() ?: return LocalNetworkContext()

        val linkProps = cm.getLinkProperties(chosen)
        val subnets = linkProps?.linkAddresses
            ?.mapNotNull { la ->
                val addr = la.address as? Inet4Address ?: return@mapNotNull null
                addr.address to la.prefixLength
            }
            .orEmpty()

        return LocalNetworkContext(
            socketFactory = chosen.socketFactory,
            interfaceName = linkProps?.interfaceName,
            ipv4Subnets = subnets,
        )
    }

    fun resolvePairingCandidates(
        payload: QrPairingPayload,
        discoveredEndpoints: List<DiscoveredMacEndpoint>,
        networkContext: LocalNetworkContext = LocalNetworkContext(),
        allowLoopbackForTest: Boolean = false,
    ): List<EndpointCandidate> {
        val matchingDiscovery = discoveredEndpoints.firstOrNull {
            it.macId.equals(payload.macId, ignoreCase = true)
        }

        val raw = buildList {
            if (matchingDiscovery != null) {
                matchingDiscovery.allLocalHosts.forEach { host ->
                    add(EndpointCandidate(host, matchingDiscovery.port))
                }
            }
            add(EndpointCandidate(payload.host, payload.port))
        }

        return orderAndFilterCandidates(raw, networkContext, allowLoopbackForTest)
    }

    fun resolveReconnectCandidates(
        macId: String,
        manualEndpoint: EndpointCandidate?,
        discoveredEndpoints: List<DiscoveredMacEndpoint>,
        lastKnownEndpoint: EndpointCandidate?,
        networkContext: LocalNetworkContext = LocalNetworkContext(),
        allowLoopbackForTest: Boolean = false,
    ): List<EndpointCandidate> {
        val matchingDiscovery = discoveredEndpoints.firstOrNull {
            it.macId.equals(macId, ignoreCase = true)
        }

        val raw = buildList {
            if (manualEndpoint != null) add(manualEndpoint)
            if (matchingDiscovery != null) {
                matchingDiscovery.allLocalHosts.forEach { host ->
                    add(EndpointCandidate(host, matchingDiscovery.port))
                }
            }
            if (lastKnownEndpoint != null) add(lastKnownEndpoint)
        }

        return orderAndFilterCandidates(raw, networkContext, allowLoopbackForTest)
    }

    internal fun orderAndFilterCandidates(
        candidates: List<EndpointCandidate>,
        networkContext: LocalNetworkContext,
        allowLoopbackForTest: Boolean = false,
    ): List<EndpointCandidate> {
        val valid = candidates
            .map { EndpointCandidate(it.host.trim(), it.port) }
            .filter {
                it.port in 1..65535 &&
                    LocalNetworkValidator.isValidLocalLiteralIp(it.host, allowLoopbackForTest)
            }
            .distinct()

        return valid.sortedBy { candidate ->
            priorityScore(candidate.host, networkContext.ipv4Subnets)
        }.take(MAX_CANDIDATES)
    }

    private fun priorityScore(host: String, localIpv4Subnets: List<Pair<ByteArray, Int>>): Int {
        val bare = host.removePrefix("[").removeSuffix("]").substringBefore('%')
        val addr = runCatching { InetAddress.getByName(bare) }.getOrNull() ?: return 99
        return when (addr) {
            is Inet4Address -> {
                if (isInAnySubnet(addr.address, localIpv4Subnets)) 0 else 1
            }
            is Inet6Address -> {
                if (!addr.isLinkLocalAddress) 2
                else if (host.contains('%')) 3
                else 4
            }
            else -> 99
        }
    }

    private fun isInAnySubnet(addrBytes: ByteArray, subnets: List<Pair<ByteArray, Int>>): Boolean {
        if (addrBytes.size != 4) return false
        return subnets.any { (netBytes, prefixLen) ->
            if (netBytes.size != 4 || prefixLen !in 1..32) return@any false
            val mask = (-1L shl (32 - prefixLen)).toInt()
            val a = ((addrBytes[0].toInt() and 0xFF) shl 24) or
                ((addrBytes[1].toInt() and 0xFF) shl 16) or
                ((addrBytes[2].toInt() and 0xFF) shl 8) or
                (addrBytes[3].toInt() and 0xFF)
            val b = ((netBytes[0].toInt() and 0xFF) shl 24) or
                ((netBytes[1].toInt() and 0xFF) shl 16) or
                ((netBytes[2].toInt() and 0xFF) shl 8) or
                (netBytes[3].toInt() and 0xFF)
            (a and mask) == (b and mask)
        }
    }

    fun resolveSocketAddress(
        host: String,
        defaultInterfaceName: String? = null,
    ): InetAddress {
        val clean = host.trim().removePrefix("[").removeSuffix("]")
        val direct = runCatching { InetAddress.getByName(clean) }.getOrNull()
        if (direct is Inet6Address && direct.scopeId != 0) {
            return direct
        }
        val ipPart = clean.substringBefore('%')
        val scopePart = clean.substringAfter('%', "").ifEmpty { defaultInterfaceName.orEmpty() }
        val bare = InetAddress.getByName(ipPart)
        if (bare is Inet6Address && bare.isLinkLocalAddress && scopePart.isNotEmpty()) {
            val nif = runCatching { NetworkInterface.getByName(scopePart) }.getOrNull()
            if (nif != null) {
                return Inet6Address.getByAddress(null, bare.address, nif)
            }
            val numericScope = scopePart.toIntOrNull()
            if (numericScope != null) {
                return Inet6Address.getByAddress(null, bare.address, numericScope)
            }
        }
        return direct ?: bare
    }
}
