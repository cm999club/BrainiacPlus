package com.cm999club.brainiac_plus

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Dopo un aggiornamento chiesto dall'app Android la chiude e non la riapre: una
 * notifica dice che è andata e la riapre con un tocco. Solo nell'APK dei
 * tester (`android/tester/AndroidManifest.xml`), e solo se l'aggiornamento
 * l'ha chiesto [AppUpdateInstaller], che ha lasciato le parole.
 */
class AppUpdatedReceiver : BroadcastReceiver() {
    private companion object {
        const val CHANNEL_ID = "brainiac_updates"
        const val NOTIFICATION_ID = 4713
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val prefs = context.getSharedPreferences(
            AppUpdateInstaller.PREFS,
            Context.MODE_PRIVATE,
        )
        val title = prefs.getString(AppUpdateInstaller.DONE_TITLE, null) ?: return
        val body = prefs.getString(AppUpdateInstaller.DONE_BODY, null)
        prefs.edit().clear().apply()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "BrainiacPlus",
                    NotificationManager.IMPORTANCE_DEFAULT,
                ),
            )
        }
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE,
        )
        manager.notify(
            NOTIFICATION_ID,
            NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setContentIntent(open)
                .build(),
        )
    }
}
