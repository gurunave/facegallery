package com.gurunave.facegallery

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps DSLR mode working while the screen is off or another app is open: Android leaves an
 * app alone while it shows a notification like this one. The work itself (copying from the
 * camera, uploading) stays where it is, in the app; this only keeps the phone awake for it.
 */
class UploadService : Service() {
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val note = notification(this, intent?.getStringExtra("text") ?: "")
        var started = false
        if (Build.VERSION.SDK_INT >= 29) {
            // A camera on the cable is a "connected device"; some phones only allow "data sync".
            for (type in intArrayOf(
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )) {
                try {
                    startForeground(ID, note, type)
                    started = true
                    break
                } catch (_: Exception) {}
            }
        } else {
            try {
                startForeground(ID, note)
                started = true
            } catch (_: Exception) {}
        }
        if (!started) {
            stopSelf()
            return START_NOT_STICKY
        }
        running = true
        try {
            if (wake == null) {
                val power = getSystemService(Context.POWER_SERVICE) as PowerManager
                wake = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "facegallery:upload").apply {
                    setReferenceCounted(false)
                    acquire(12 * 60 * 60 * 1000L)
                }
            }
            if (wifi == null) {
                val manager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                @Suppress("DEPRECATION")
                wifi = manager.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "facegallery:upload").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
        } catch (_: Exception) {}
        return START_NOT_STICKY
    }

    /** The app was swiped away: nothing is uploading any more, so don't pretend. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        try { wake?.release() } catch (_: Exception) {}
        try { wifi?.release() } catch (_: Exception) {}
        wake = null
        wifi = null
        super.onDestroy()
    }

    companion object {
        private const val ID = 41
        private const val CHANNEL = "uploading"
        @Volatile var running = false

        /** Changes the line in the notification (for example "12 photos uploaded"). */
        fun update(context: Context, text: String) {
            if (!running) return
            try {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.notify(ID, notification(context, text))
            } catch (_: Exception) {}
        }

        private fun notification(context: Context, text: String): Notification {
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val tap = PendingIntent.getActivity(
                context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Uploading photos", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            return builder
                .setContentTitle("Face Gallery: DSLR mode is on")
                .setContentText(text.ifBlank { "Photos from the camera upload by themselves" })
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentIntent(tap)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .build()
        }
    }
}
