package io.github.npv2k1.screenhub

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import java.net.Inet4Address
import java.net.InetAddress
import java.util.ArrayDeque
import java.util.concurrent.Executors

/**
 * Discovers the paired Mac on the local Wi-Fi network via Bonjour/NSD (`_screenhub._tcp.`)
 * and matches the TXT `fp` prefix so DHCP address changes reconnect automatically.
 */
class HostDiscovery(
    context: Context,
    private val expectedFingerprintPrefix: String,
    private val onResolved: (host: String, port: Int) -> Unit,
) : AutoCloseable {
    private val nsdManager = context.applicationContext.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val lock = Any()
    private val executor = Executors.newSingleThreadExecutor()

    private var closed = false
    private var discovering = false
    private var resolvingLegacy = false
    private val pendingLegacy = ArrayDeque<NsdServiceInfo>()
    private val activeCallbacks = HashMap<String, Any>()

    private val discoveryListener = object : NsdManager.DiscoveryListener {
        override fun onDiscoveryStarted(serviceType: String) = Unit

        override fun onServiceFound(serviceInfo: NsdServiceInfo) {
            if (!serviceInfo.serviceType.startsWith("_screenhub._tcp")) return
            synchronized(lock) {
                if (closed) return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                registerModernCallback(serviceInfo)
            } else {
                enqueueLegacyResolve(serviceInfo)
            }
        }

        override fun onServiceLost(serviceInfo: NsdServiceInfo) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val callback = synchronized(lock) { activeCallbacks.remove(serviceInfo.serviceName) }
                if (callback is NsdManager.ServiceInfoCallback) {
                    try {
                        nsdManager.unregisterServiceInfoCallback(callback)
                    } catch (_: IllegalArgumentException) {
                    }
                }
            }
        }

        override fun onDiscoveryStopped(serviceType: String) = Unit

        override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
            synchronized(lock) { discovering = false }
        }

        override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
    }

    fun start() {
        synchronized(lock) {
            if (closed || discovering) return
            discovering = true
        }
        try {
            nsdManager.discoverServices(Pairing.BONJOUR_TYPE, NsdManager.PROTOCOL_DNS_SD, discoveryListener)
        } catch (_: IllegalArgumentException) {
            synchronized(lock) { discovering = false }
        }
    }

    override fun close() {
        val wasDiscovering: Boolean
        val callbacks: List<Any>
        synchronized(lock) {
            if (closed) return
            closed = true
            wasDiscovering = discovering
            discovering = false
            pendingLegacy.clear()
            callbacks = activeCallbacks.values.toList()
            activeCallbacks.clear()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            for (cb in callbacks) {
                if (cb is NsdManager.ServiceInfoCallback) {
                    try {
                        nsdManager.unregisterServiceInfoCallback(cb)
                    } catch (_: IllegalArgumentException) {
                    }
                }
            }
        }
        if (wasDiscovering) {
            try {
                nsdManager.stopServiceDiscovery(discoveryListener)
            } catch (_: IllegalArgumentException) {
            }
        }
        executor.shutdownNow()
    }

    private fun registerModernCallback(serviceInfo: NsdServiceInfo) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return
        val name = serviceInfo.serviceName
        val callback = object : NsdManager.ServiceInfoCallback {
            override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) = Unit

            override fun onServiceUpdated(updated: NsdServiceInfo) {
                val fp = updated.attributes["fp"]?.toString(Charsets.UTF_8) ?: return
                if (!fp.equals(expectedFingerprintPrefix, ignoreCase = true)) return
                val host = pickAddress(updated.hostAddresses) ?: return
                val port = updated.port
                if (port in 1..65535 && !isClosed()) {
                    onResolved(host, port)
                }
            }

            override fun onServiceLost() = Unit

            override fun onServiceInfoCallbackUnregistered() = Unit
        }

        val previous = synchronized(lock) {
            if (closed) return
            activeCallbacks.put(name, callback)
        }
        if (previous is NsdManager.ServiceInfoCallback) {
            try {
                nsdManager.unregisterServiceInfoCallback(previous)
            } catch (_: IllegalArgumentException) {
            }
        }
        try {
            nsdManager.registerServiceInfoCallback(serviceInfo, executor, callback)
        } catch (_: IllegalArgumentException) {
            synchronized(lock) { activeCallbacks.remove(name, callback) }
        }
    }

    private fun enqueueLegacyResolve(serviceInfo: NsdServiceInfo) {
        val next = synchronized(lock) {
            if (closed) return
            if (resolvingLegacy) {
                pendingLegacy.addLast(serviceInfo)
                null
            } else {
                resolvingLegacy = true
                serviceInfo
            }
        }
        if (next != null) {
            resolveLegacy(next)
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveLegacy(serviceInfo: NsdServiceInfo) {
        val listener = object : NsdManager.ResolveListener {
            override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {
                finishLegacyResolve()
            }

            override fun onServiceResolved(info: NsdServiceInfo) {
                val fp = info.attributes["fp"]?.toString(Charsets.UTF_8)
                val host = info.host?.hostAddress
                val port = info.port
                if (fp != null && fp.equals(expectedFingerprintPrefix, ignoreCase = true) &&
                    !host.isNullOrEmpty() && port in 1..65535 && !isClosed()
                ) {
                    onResolved(host, port)
                }
                finishLegacyResolve()
            }
        }
        try {
            nsdManager.resolveService(serviceInfo, listener)
        } catch (_: IllegalArgumentException) {
            finishLegacyResolve()
        }
    }

    private fun finishLegacyResolve() {
        val next = synchronized(lock) {
            if (closed || pendingLegacy.isEmpty()) {
                resolvingLegacy = false
                null
            } else {
                pendingLegacy.removeFirst()
            }
        }
        if (next != null) {
            resolveLegacy(next)
        }
    }

    private fun isClosed(): Boolean = synchronized(lock) { closed }

    private fun pickAddress(addresses: List<InetAddress>): String? {
        val ipv4 = addresses.firstOrNull { it is Inet4Address && !it.isLoopbackAddress && !it.isLinkLocalAddress }
        if (ipv4 != null) return ipv4.hostAddress
        return addresses.firstOrNull { !it.isLoopbackAddress && !it.isLinkLocalAddress }?.hostAddress
    }
}
