package com.gurunave.facegallery

import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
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
                "stop" -> {
                    camera?.stop()
                    camera = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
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
        camera?.stop()
        camera = null
        super.onDestroy()
    }
}
