package com.droidbridge.android.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import com.droidbridge.android.network.discovery.DiscoveredMacEndpoint
import com.droidbridge.android.network.protocol.QrPairingPayload
import java.io.InputStream
import java.io.OutputStream
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.net.SocketAddress
import java.nio.channels.SocketChannel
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
            } else if (lastKnownEndpoint != null) {
                add(lastKnownEndpoint)
            }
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

/**
 * Wraps a [SocketFactory] (such as a Wi-Fi `Network.socketFactory`) so that `Socket.connect(...)`
 * preserves the resolved IPv6 link-local `NetworkInterface` scope even when OkHttp 4.12.0
 * bypasses custom `Dns.lookup` for literal IPv6 addresses.
 */
internal class ScopedLocalSocketFactory(
    private val delegate: SocketFactory,
    private val expectedHost: String,
    private val defaultInterfaceName: String?,
    private val onConnectAttempt: ((InetAddress, Int) -> Unit)? = null,
) : SocketFactory() {

    override fun createSocket(): Socket =
        if (onConnectAttempt == null && !expectedHost.contains(':')) {
            delegate.createSocket()
        } else {
            ScopedSocket(delegate.createSocket())
        }

    override fun createSocket(host: String?, port: Int): Socket {
        val s = createSocket()
        val addr = if (host != null) PeerEndpointResolver.resolveSocketAddress(host, defaultInterfaceName) else null
        if (addr != null) {
            s.connect(InetSocketAddress(addr, port))
        }
        return s
    }

    override fun createSocket(host: String?, port: Int, localHost: InetAddress?, localPort: Int): Socket {
        val s = createSocket()
        if (localHost != null) s.bind(InetSocketAddress(localHost, localPort))
        val addr = if (host != null) PeerEndpointResolver.resolveSocketAddress(host, defaultInterfaceName) else null
        if (addr != null) {
            s.connect(InetSocketAddress(addr, port))
        }
        return s
    }

    override fun createSocket(host: InetAddress?, port: Int): Socket {
        val s = createSocket()
        if (host != null) s.connect(InetSocketAddress(host, port))
        return s
    }

    override fun createSocket(address: InetAddress?, port: Int, localAddress: InetAddress?, localPort: Int): Socket {
        val s = createSocket()
        if (localAddress != null) s.bind(InetSocketAddress(localAddress, localPort))
        if (address != null) s.connect(InetSocketAddress(address, port))
        return s
    }

    private inner class ScopedSocket(
        private val inner: Socket,
    ) : Socket() {
        override fun connect(endpoint: SocketAddress?) = connect(endpoint, 0)

        override fun connect(endpoint: SocketAddress?, timeout: Int) {
            if (endpoint is InetSocketAddress) {
                val addr = endpoint.address
                val needsScope = addr is Inet6Address &&
                    (addr.isLinkLocalAddress || (expectedHost.contains(':') && expectedHost.contains('%')))
                val finalAddr = if (needsScope) {
                    PeerEndpointResolver.resolveSocketAddress(expectedHost, defaultInterfaceName)
                } else {
                    addr
                }
                onConnectAttempt?.invoke(finalAddr, endpoint.port)
                inner.connect(InetSocketAddress(finalAddr, endpoint.port), timeout)
            } else {
                inner.connect(endpoint, timeout)
            }
        }

        override fun bind(bindpoint: SocketAddress?) = inner.bind(bindpoint)
        override fun getInetAddress(): InetAddress? = inner.inetAddress
        override fun getLocalAddress(): InetAddress = inner.localAddress
        override fun getPort(): Int = inner.port
        override fun getLocalPort(): Int = inner.localPort
        override fun getRemoteSocketAddress(): SocketAddress? = inner.remoteSocketAddress
        override fun getLocalSocketAddress(): SocketAddress? = inner.localSocketAddress
        override fun getChannel(): SocketChannel? = inner.channel
        override fun getInputStream(): InputStream = inner.getInputStream()
        override fun getOutputStream(): OutputStream = inner.getOutputStream()
        override fun setTcpNoDelay(on: Boolean) { inner.tcpNoDelay = on }
        override fun getTcpNoDelay(): Boolean = inner.tcpNoDelay
        override fun setSoLinger(on: Boolean, linger: Int) = inner.setSoLinger(on, linger)
        override fun getSoLinger(): Int = inner.getSoLinger()
        override fun sendUrgentData(data: Int) = inner.sendUrgentData(data)
        override fun setOOBInline(on: Boolean) { inner.oobInline = on }
        override fun getOOBInline(): Boolean = inner.oobInline
        override fun setSoTimeout(timeout: Int) { inner.soTimeout = timeout }
        override fun getSoTimeout(): Int = inner.soTimeout
        override fun setSendBufferSize(size: Int) { inner.sendBufferSize = size }
        override fun getSendBufferSize(): Int = inner.sendBufferSize
        override fun setReceiveBufferSize(size: Int) { inner.receiveBufferSize = size }
        override fun getReceiveBufferSize(): Int = inner.receiveBufferSize
        override fun setKeepAlive(on: Boolean) { inner.keepAlive = on }
        override fun getKeepAlive(): Boolean = inner.keepAlive
        override fun setTrafficClass(tc: Int) { inner.trafficClass = tc }
        override fun getTrafficClass(): Int = inner.trafficClass
        override fun setReuseAddress(on: Boolean) { inner.reuseAddress = on }
        override fun getReuseAddress(): Boolean = inner.reuseAddress
        override fun close() = inner.close()
        override fun shutdownInput() = inner.shutdownInput()
        override fun shutdownOutput() = inner.shutdownOutput()
        override fun isConnected(): Boolean = inner.isConnected
        override fun isBound(): Boolean = inner.isBound
        override fun isClosed(): Boolean = inner.isClosed
        override fun isInputShutdown(): Boolean = inner.isInputShutdown
        override fun isOutputShutdown(): Boolean = inner.isOutputShutdown
        override fun setPerformancePreferences(connectionTime: Int, latency: Int, bandwidth: Int) =
            inner.setPerformancePreferences(connectionTime, latency, bandwidth)
    }
}
