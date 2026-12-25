package com.meshcore.meshcore_open

import android.content.Context
import android.os.PowerManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Short partial wake locks for the moments a Dart timer has to fire while the
 * screen is off. Dart timers do not advance while the CPU sleeps.
 *
 * Every lock has a time limit that Android enforces, so a missed release
 * cannot keep the phone awake.
 */
class CpuWakePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    companion object {
        private const val MAX_HOLD_MS = 5 * 60_000L
    }

    private var channel: MethodChannel? = null
    private var powerManager: PowerManager? = null
    private val locks = mutableMapOf<String, PowerManager.WakeLock>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        powerManager = binding.applicationContext
            .getSystemService(Context.POWER_SERVICE) as? PowerManager
        channel = MethodChannel(binding.binaryMessenger, "meshcore_open/cpu_wake")
            .also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        for (lock in locks.values) if (lock.isHeld) lock.release()
        locks.clear()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "hold") {
            result.notImplemented()
            return
        }
        val reason = call.argument<String>("reason")
        val millis = call.argument<Number>("millis")?.toLong()
        if (reason == null || millis == null || millis <= 0) {
            result.error("invalid_args", "reason and a positive millis are required", null)
            return
        }
        // Not reference counted: a new acquire replaces the previous limit.
        val lock = locks.getOrPut(reason) {
            val manager = powerManager
            if (manager == null) {
                result.success(false)
                return
            }
            manager.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MeshCore:$reason")
                .apply { setReferenceCounted(false) }
        }
        lock.acquire(millis.coerceAtMost(MAX_HOLD_MS))
        result.success(true)
    }
}
