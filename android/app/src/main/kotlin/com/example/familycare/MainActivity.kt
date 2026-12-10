package com.example.familycare

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val alarmChannelName = "familycare/alarm_keys"
    private var alarmChannel: MethodChannel? = null
    private var alarmActive: Boolean = false
    private var screenOffReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        alarmChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, alarmChannelName)
        alarmChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "registerAlarmKeys" -> {
                    alarmActive = true
                    registerScreenOffReceiver()
                    result.success(null)
                }
                "unregisterAlarmKeys" -> {
                    alarmActive = false
                    unregisterScreenOffReceiver()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (alarmActive && event.action == KeyEvent.ACTION_DOWN) {
            if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP ||
                event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN
            ) {
                alarmChannel?.invokeMethod("onVolumeSnooze", null)
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    private fun registerScreenOffReceiver() {
        if (screenOffReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == Intent.ACTION_SCREEN_OFF && alarmActive) {
                    alarmChannel?.invokeMethod("onPowerComplete", null)
                }
            }
        }
        screenOffReceiver = receiver
        registerReceiver(receiver, IntentFilter(Intent.ACTION_SCREEN_OFF))
    }

    private fun unregisterScreenOffReceiver() {
        val receiver = screenOffReceiver ?: return
        try {
            unregisterReceiver(receiver)
        } catch (_: Exception) {
        }
        screenOffReceiver = null
    }

    override fun onDestroy() {
        unregisterScreenOffReceiver()
        super.onDestroy()
    }
}
