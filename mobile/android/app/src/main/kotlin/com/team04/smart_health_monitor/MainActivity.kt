package com.team04.smart_health_monitor

import android.app.*
import android.bluetooth.BluetoothManager
import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
    }
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "atlas/ble").setMethodCallHandler { call, result ->
            val service = Intent(this, MonitorService::class.java)
            try {
                when (call.method) {
                    "sdk" -> result.success(Build.VERSION.SDK_INT)
                    "bonded" -> {
                        val manager = getSystemService(BluetoothManager::class.java)
                        val address = call.argument<String>("address")
                        result.success(manager.adapter?.bondedDevices?.any { it.address == address } == true)
                    }
                    "start" -> {
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(service)
                        else startService(service)
                        result.success(null)
                    }
                    "stop" -> { stopService(service); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: RuntimeException) {
                result.error("ble", "Check Bluetooth permissions and reopen the app.", null)
            }
        }
    }

    override fun onDestroy() {
        if (!isChangingConfigurations) stopService(Intent(this, MonitorService::class.java))
        super.onDestroy()
    }
}

// Keep the process hosting the Flutter BLE subscription foreground while the
// user-requested connection is active. Never resurrect a stopped engine.
class MonitorService : Service() {
    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val channel = "watch_link"
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(channel, "Watch connection", NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val notification = builder.setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("Pulse Atlas")
            .setContentText("Watch monitoring active. Open Watch & storage to disconnect.")
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .setOngoing(true).build()
        startForeground(4010, notification)
        return START_NOT_STICKY
    }
}
