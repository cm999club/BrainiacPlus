package com.cm999club.brainiac_plus

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the microphone alive while the app is not on screen.
 *
 * Since Android 9 a background app that records gets silence, not an
 * error: without this, pressing Home left the screen claiming «Sto
 * trasmettendo» while the desktop received nothing. A foreground service of
 * type microphone is the one sanctioned way to keep recording — and it
 * comes with a notification, which is the point: an open microphone must
 * always be visible.
 */
class MicForegroundService : Service() {

    companion object {
        private const val CHANNEL_ID = "brainiac_mic"
        private const val NOTIFICATION_ID = 4712

        fun start(context: Context) {
            ContextCompat.startForegroundService(
                context,
                Intent(context, MicForegroundService::class.java),
            )
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, MicForegroundService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Microfono verso il desktop",
                    NotificationManager.IMPORTANCE_LOW,
                ),
            )
        }

        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("BrainiacPlus ti sta ascoltando")
            .setContentText("Il microfono trasmette al tuo computer. Tocca per aprire.")
            .setOngoing(true)
            .setContentIntent(open)
            .build()

        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        } else {
            0
        }
        try {
            ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, type)
        } catch (_: Exception) {
            // Not allowed right now (started from the background): recording
            // still works while the app is on screen, which is where it was
            // started from. Better that than crashing the app.
            stopSelf()
        }
        return START_NOT_STICKY
    }
}
