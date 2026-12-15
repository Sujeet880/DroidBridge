package com.droidbridge.android.network.discovery

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.util.Log
import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

data class ValidatedTxtMetadata(
    val version: Int,
    val macId: String,
    val displayName: String,
)

data class DiscoveredMacEndpoint(
    val serviceName: String,
    val macId: String,
    val displayName: String,
    val host: String,
    val port: Int,
    val allLocalHosts: List<String>,
)

/**
 * Pure Kotlin TXT record validator for `_droidbridge._tcp` DNS-SD advertisements.
 * Treats all advertisements as untrusted metadata only.
 */
object TxtRecordValidator {

    fun parse(attributes: Map<String, ByteArray?>): ValidatedTxtMetadata? {
        val vRaw = attributes["v"]?.toString(Charsets.UTF_8)?.trim() ?: return null
        val version = vRaw.toIntOrNull() ?: return null
        if (version != ProtocolJsonParser.SUPPORTED_VERSION) return null

        val macId = attributes["id"]?.toString(Charsets.UTF_8)?.trim() ?: return null
        if (!ProtocolJsonParser.isValidUuid(macId)) return null

        val name = attributes["name"]?.toString(Charsets.UTF_8)?.trim() ?: return null
        if (name.isEmpty()) return null

        return ValidatedTxtMetadata(
            version = version,
            macId = macId.lowercase(),
            displayName = name,
        )
    }

    fun selectPreferredLocalHost(
        addresses: List<InetAddress>,
        allowLoopbackForTest: Boolean = false,
    ): List<String> {
        val permitted = addresses.filter {
            LocalNetworkValidator.isPermittedLocalAddress(it, allowLoopbackForTest)
        }
        // Prefer IPv4 site-local first, then IPv6 ULA / link-local (preserving %scopeId via hostAddress)
        val sorted = permitted.sortedWith(
            compareBy<InetAddress>(
                { it !is Inet4Address },
                { it is Inet6Address && it.isLinkLocalAddress },
            ),
        )
        return sorted.mapNotNull { it.hostAddress }.distinct()
    }
}

/**
 * Native Android [NsdManager] discovery for `_droidbridge._tcp`.
 * Uses [NsdManager.ServiceInfoCallback] on API 34+ and `resolveService()` on API 26-33.
 */
class NsdDiscoveryManager(
    context: Context,
) {
    private val appContext = context.applicationContext
    private val nsdManager = appContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val connectivityManager =
        appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager

    private val _discoveredEndpoints = MutableStateFlow<List<DiscoveredMacEndpoint>>(emptyList())
    val discoveredEndpoints: StateFlow<List<DiscoveredMacEndpoint>> =
        _discoveredEndpoints.asStateFlow()

    private val _isDiscovering = MutableStateFlow(false)
    val isDiscovering: StateFlow<Boolean> = _isDiscovering.asStateFlow()

    private val _discoveryError = MutableStateFlow<String?>(null)
    val discoveryError: StateFlow<String?> = _discoveryError.asStateFlow()

    private val generation = AtomicLong(0L)
    private var activeDiscoveryListener: NsdManager.DiscoveryListener? = null
    private var activeNetworkCallback: ConnectivityManager.NetworkCallback? = null
    private val activeServiceCallbacks =
        ConcurrentHashMap<String, NsdManager.ServiceInfoCallback>()

    fun startDiscovery() {
        val manager = nsdManager ?: run {
            _discoveryError.value = "Network Service Discovery is unavailable on this device."
            return
        }
        stopDiscovery()
        _discoveryError.value = null
        val currentGen = generation.incrementAndGet()
        registerNetworkMonitor(currentGen)

        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {
                if (generation.get() == currentGen) {
                    _isDiscovering.value = true
                }
            }

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (generation.get() != currentGen) return
                if (!serviceInfo.serviceType.contains(SERVICE_TYPE_PREFIX)) return
                resolveFoundService(manager, serviceInfo, currentGen)
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                if (generation.get() != currentGen) return
                unregisterCallbackFor(manager, serviceInfo.serviceName)
                _discoveredEndpoints.update { list ->
                    list.filterNot { it.serviceName == serviceInfo.serviceName }
                }
            }

            override fun onDiscoveryStopped(serviceType: String) {
                if (generation.get() == currentGen) {
                    _isDiscovering.value = false
                }
            }

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                if (generation.get() == currentGen) {
                    _isDiscovering.value = false
                    _discoveryError.value = "Unable to start local discovery (code $errorCode)."
                }
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                if (generation.get() == currentGen) {
                    _isDiscovering.value = false
                }
            }
        }

        activeDiscoveryListener = listener
        runCatching {
            manager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        }.onFailure { error ->
            _isDiscovering.value = false
            _discoveryError.value = error.message ?: "Local discovery failed to start."
        }
    }

    fun stopDiscovery() {
        val currentGen = generation.incrementAndGet()
        val manager = nsdManager
        activeDiscoveryListener?.let { listener ->
            runCatching { manager?.stopServiceDiscovery(listener) }
        }
        activeDiscoveryListener = null

        if (manager != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            activeServiceCallbacks.values.forEach { cb ->
                runCatching { manager.unregisterServiceInfoCallback(cb) }
            }
        }
        activeServiceCallbacks.clear()

        activeNetworkCallback?.let { cb ->
            runCatching { connectivityManager?.unregisterNetworkCallback(cb) }
        }
        activeNetworkCallback = null

        if (generation.get() == currentGen) {
            _isDiscovering.value = false
            _discoveredEndpoints.value = emptyList()
        }
    }

    private fun resolveFoundService(
        manager: NsdManager,
        serviceInfo: NsdServiceInfo,
        expectedGen: Long,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            unregisterCallbackFor(manager, serviceInfo.serviceName)
            val callback = object : NsdManager.ServiceInfoCallback {
                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {}

                override fun onServiceUpdated(updatedInfo: NsdServiceInfo) {
                    if (generation.get() != expectedGen) return
                    val addrs = updatedInfo.hostAddresses
                    handleResolvedInfo(updatedInfo, addrs)
                }

                override fun onServiceLost() {
                    if (generation.get() != expectedGen) return
                    _discoveredEndpoints.update { list ->
                        list.filterNot { it.serviceName == serviceInfo.serviceName }
                    }
                }

                override fun onServiceInfoCallbackUnregistered() {}
            }
            activeServiceCallbacks[serviceInfo.serviceName] = callback
            runCatching {
                manager.registerServiceInfoCallback(serviceInfo, appContext.mainExecutor, callback)
            }
        } else {
            @Suppress("DEPRECATION")
            manager.resolveService(
                serviceInfo,
                object : NsdManager.ResolveListener {
                    override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {}

                    override fun onServiceResolved(resolvedInfo: NsdServiceInfo) {
                        if (generation.get() != expectedGen) return
                        @Suppress("DEPRECATION")
                        val hostAddr = resolvedInfo.host
                        handleResolvedInfo(resolvedInfo, listOfNotNull(hostAddr))
                    }
                },
            )
        }
    }

    private fun handleResolvedInfo(info: NsdServiceInfo, addresses: List<InetAddress>) {
        val txt = TxtRecordValidator.parse(info.attributes) ?: return
        val port = info.port
        if (port !in 1..65535) return
        val localHosts = TxtRecordValidator.selectPreferredLocalHost(addresses)
        val primaryHost = localHosts.firstOrNull() ?: return

        val endpoint = DiscoveredMacEndpoint(
            serviceName = info.serviceName,
            macId = txt.macId,
            displayName = txt.displayName,
            host = primaryHost,
            port = port,
            allLocalHosts = localHosts,
        )
        runCatching { Log.i("DroidBridgeNsd", "Resolved macId=${endpoint.macId} port=$port hosts=$localHosts") }

        _discoveredEndpoints.update { current ->
            val filtered = current.filterNot {
                it.macId == endpoint.macId || it.serviceName == endpoint.serviceName
            }
            filtered + endpoint
        }
    }

    private fun unregisterCallbackFor(manager: NsdManager, serviceName: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            activeServiceCallbacks.remove(serviceName)?.let { cb ->
                runCatching { manager.unregisterServiceInfoCallback(cb) }
            }
        }
    }

    private fun registerNetworkMonitor(expectedGen: Long) {
        val cm = connectivityManager ?: return
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .build()

        val hadLostNetwork = AtomicBoolean(false)
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (generation.get() == expectedGen && hadLostNetwork.compareAndSet(true, false)) {
                    startDiscovery()
                }
            }

            override fun onLost(network: Network) {
                if (generation.get() == expectedGen) {
                    hadLostNetwork.set(true)
                    _discoveredEndpoints.value = emptyList()
                }
            }
        }
        activeNetworkCallback = callback
        runCatching { cm.registerNetworkCallback(request, callback) }
    }

    companion object {
        const val SERVICE_TYPE = "_droidbridge._tcp."
        private const val SERVICE_TYPE_PREFIX = "_droidbridge._tcp"
    }
}
