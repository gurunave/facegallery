package com.gurunave.facegallery

import android.os.Handler
import android.os.Looper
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
                "stop" -> {
                    camera?.stop()
                    camera = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        camera?.stop()
        camera = null
        super.onDestroy()
    }
}
