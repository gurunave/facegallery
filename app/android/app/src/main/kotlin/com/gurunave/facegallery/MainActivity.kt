package com.gurunave.facegallery

import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.VibrationEffect
import android.os.Vibrator
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var camera: CameraLink? = null
    private var events: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // DSLR mode: copy new photos from a camera on the USB port (see CameraLink).
        EventChannel(messenger, "facegallery/camera/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) { events = sink }
            override fun onCancel(arguments: Any?) { events = null }
        })
        MethodChannel(messenger, "facegallery/camera").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    if (camera == null) {
                        camera = CameraLink(applicationContext) { event -> main.post { events?.success(event) } }
                    }
                    camera?.start()
                    result.success(null)
                }
                "pause" -> {
                    camera?.setPaused(call.arguments == true)
                    result.success(null)
                }
                "sendAgain" -> result.success(camera?.sendAgain((call.arguments as? Int) ?: 0) ?: false)
                "deleteCopy" -> {
                    val id = (call.arguments as? String)?.toLongOrNull()
                    val link = camera ?: CameraLink(applicationContext) { }
                    result.success(id != null && link.deleteCopy(id))
                }
                "alarm" -> {
                    alarm()
                    result.success(null)
                }
                "health" -> result.success(health())
                "background" -> {
                    val args = call.arguments as? Map<*, *>
                    background(args?.get("on") == true, (args?.get("text") as? String) ?: "")
                    result.success(null)
                }
                "stop" -> {
                    camera?.stop()
                    camera = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Battery and free space: a flat or full phone stops the photos. */
    private fun health(): Map<String, Any>? = try {
        val battery = getSystemService(BATTERY_SERVICE) as BatteryManager
        mapOf(
            "freeMb" to (StatFs(Environment.getDataDirectory().path).availableBytes / (1024 * 1024)).toInt(),
            "battery" to battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
            "charging" to battery.isCharging,
        )
    } catch (_: Exception) {
        null
    }

    /** Keeps uploading with the screen off or another app open (see UploadService). */
    private fun background(on: Boolean, text: String) {
        val intent = Intent(this, UploadService::class.java)
        try {
            if (!on) {
                stopService(intent)
            } else if (UploadService.running) {
                UploadService.update(this, text)
            } else {
                // The notification shows what is going on; uploading carries on without it too.
                if (Build.VERSION.SDK_INT >= 33 &&
                    checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
                    requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 71)
                }
                intent.putExtra("text", text)
                if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
            }
        } catch (_: Exception) {}
    }

    /** A loud beep and a buzz: the cable is out or uploads are stuck, and nobody is looking. */
    private fun alarm() {
        try {
            val tone = ToneGenerator(AudioManager.STREAM_ALARM, 100)
            tone.startTone(ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD, 900)
            main.postDelayed({ tone.release() }, 1500)
        } catch (_: Exception) {}
        try {
            @Suppress("DEPRECATION")
            val vibrator = getSystemService(VIBRATOR_SERVICE) as Vibrator
            if (Build.VERSION.SDK_INT >= 26) {
                vibrator.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 300, 150, 300), -1))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(600)
            }
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        background(false, "")
        camera?.stop()
        camera = null
        super.onDestroy()
    }
}
