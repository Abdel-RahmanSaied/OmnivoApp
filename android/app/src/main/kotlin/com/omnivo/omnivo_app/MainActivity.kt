package com.omnivo.omnivo_app

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Minimal native bridge: holds a Wi-Fi MulticastLock during SSDP discovery so
 * replies are not filtered by the Wi-Fi driver. Released after each scan and
 * when the activity is destroyed. (Pigeon deliberately not used for two
 * methods — see docs/engineering/DEPENDENCIES.md.)
 */
class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.omnivo/network")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquireMulticastLock" -> result.success(acquireMulticastLock())
                    "releaseMulticastLock" -> { releaseMulticastLock(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
    }

    private fun acquireMulticastLock(): Boolean {
        return try {
            val lock = multicastLock ?: (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createMulticastLock("omnivo-ssdp")
                .apply { setReferenceCounted(false) }
            if (!lock.isHeld) lock.acquire()
            multicastLock = lock
            true
        } catch (e: SecurityException) {
            false
        }
    }

    private fun releaseMulticastLock() {
        multicastLock?.let { if (it.isHeld) it.release() }
    }

    override fun onDestroy() {
        releaseMulticastLock()
        super.onDestroy()
    }
}
