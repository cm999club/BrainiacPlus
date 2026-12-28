package com.cm999club.brainiac_plus

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import kotlin.concurrent.thread

/**
 * Installa una versione nuova di BrainiacPlus scaricata da GitHub, per il
 * solo APK dei tester.
 *
 * Il codice è in ogni build, ma senza REQUEST_INSTALL_PACKAGES non può fare
 * niente: quel permesso lo aggiunge `android/tester/AndroidManifest.xml`, mai
 * la build per Google Play, che vieta alle app di aggiornarsi da sé.
 *
 * Il sistema rifiuta comunque un APK con un'altra firma; controllarla prima
 * serve a dire perché, senza far confermare un'installazione che non può
 * riuscire. Gli errori sono codici: le parole le mette `android_update.dart`.
 */
class AppUpdateInstaller(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    companion object {
        const val PREFS = "app_update"
        const val DONE_TITLE = "doneTitle"
        const val DONE_BODY = "doneBody"
        private const val ACTION_STATUS = "com.cm999club.brainiacplus.UPDATE_STATUS"

        // Quanto aspettare l'esito dopo che la finestra di conferma si è
        // chiusa: qualche telefono non lo manda se si tocca fuori.
        private const val SILENT_CANCEL_MS = 4000L
    }

    /** Un rifiuto con il suo codice per Dart. */
    private class Refused(val code: String) : Exception(code)

    private val app: Context = activity.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "brainiac/app_update")

    // Un'installazione per volta: la risposta che Dart aspetta.
    private var pending: MethodChannel.Result? = null
    private var sessionId = -1
    private var receiver: BroadcastReceiver? = null

    // La conferma del sistema: Android la fa aprire solo a un'app davanti.
    private var confirm: Intent? = null
    private var confirming = false
    private var resumed = false

    private val silentCancel = Runnable { finish("aborted") }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstall" -> result.success(canInstall())
                "openInstallSettings" -> openSettings(result)
                "check" -> work(result) {
                    check(apk(call.argument("path")))
                    null
                }
                "install" -> install(
                    call.argument("path"),
                    call.argument("doneTitle"),
                    call.argument("doneBody"),
                    result,
                )
                else -> result.notImplemented()
            }
        }
    }

    fun onResume() {
        resumed = true
        if (confirm != null) {
            showConfirm()
        } else if (confirming) {
            confirming = false
            main.postDelayed(silentCancel, SILENT_CANCEL_MS)
        }
    }

    fun onPause() {
        resumed = false
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        main.removeCallbacks(silentCancel)
        stopListening()
        pending = null
    }

    private fun declared(permission: String): Boolean {
        val info = app.packageManager.getPackageInfo(
            app.packageName,
            PackageManager.GET_PERMISSIONS,
        )
        return info.requestedPermissions?.contains(permission) == true
    }

    private fun canInstall(): Boolean {
        if (!declared(Manifest.permission.REQUEST_INSTALL_PACKAGES)) return false
        // Prima di Android 8 il permesso è uno solo per tutto il telefono, e
        // lo chiede il sistema al momento.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return app.packageManager.canRequestPackageInstalls()
    }

    private fun openSettings(result: MethodChannel.Result) {
        try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${app.packageName}"),
                )
            } else {
                Intent(Settings.ACTION_SECURITY_SETTINGS)
            }
            activity.startActivity(intent)
            result.success(null)
        } catch (_: Exception) {
            result.error("settings", null, null)
        }
    }

    /** Fuori dal thread della finestra: leggere un APK dura. */
    private fun work(result: MethodChannel.Result, block: () -> Any?) {
        thread(name = "app-update") {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (e: Refused) {
                main.post { result.error(e.code, null, null) }
            } catch (_: Exception) {
                main.post { result.error("failed", null, null) }
            }
        }
    }

    /** Solo un file della cache dell'app, dove lo scarica Dart. */
    private fun apk(path: String?): File {
        val file = File(path ?: throw Refused("failed")).canonicalFile
        val cache = app.cacheDir.canonicalFile
        if (!file.startsWith(cache) || !file.isFile) throw Refused("failed")
        return file
    }

    @Suppress("DEPRECATION")
    private fun signingFlag(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }

    /** Le impronte dei certificati che firmano adesso [info]. */
    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo): Set<String> {
        val certificates = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners
        } else {
            info.signatures
        }
        return certificates.orEmpty().map { signature ->
            MessageDigest.getInstance("SHA-256")
                .digest(signature.toByteArray())
                .joinToString("") { "%02x".format(it) }
        }.toSet()
    }

    private fun check(file: File) {
        val packages = app.packageManager
        val fresh = packages.getPackageArchiveInfo(file.path, signingFlag())
            ?: throw Refused("package")
        if (fresh.packageName != app.packageName) throw Refused("package")
        val current = packages.getPackageInfo(app.packageName, signingFlag())
        val freshSigners = signers(fresh)
        // Qualche versione di Android non dice chi firma un APK non ancora
        // installato: allora decide il sistema.
        if (freshSigners.isNotEmpty() && freshSigners != signers(current)) {
            throw Refused("signature")
        }
        if (PackageInfoCompat.getLongVersionCode(fresh) <=
            PackageInfoCompat.getLongVersionCode(current)
        ) {
            throw Refused("older")
        }
    }

    private fun install(
        path: String?,
        doneTitle: String?,
        doneBody: String?,
        result: MethodChannel.Result,
    ) {
        if (pending != null) {
            result.error("failed", null, null)
            return
        }
        if (!canInstall()) {
            result.error("permission", null, null)
            return
        }
        pending = result
        listen()
        thread(name = "app-update") {
            var opened = -1
            val installer = app.packageManager.packageInstaller
            try {
                val file = apk(path)
                opened = installer.createSession(sessionParams(file))
                installer.openSession(opened).use { session ->
                    session.openWrite("brainiacplus.apk", 0, file.length()).use { out ->
                        file.inputStream().use { it.copyTo(out, 1 shl 16) }
                        session.fsync(out)
                    }
                    val id = opened
                    main.post { sessionId = id }
                    // commit() può chiudere l'app subito: le parole della
                    // notifica si salvano prima.
                    app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                        .putString(DONE_TITLE, doneTitle)
                        .putString(DONE_BODY, doneBody)
                        .commit()
                    session.commit(statusIntent(opened).intentSender)
                }
            } catch (e: Exception) {
                if (opened != -1) {
                    try {
                        installer.abandonSession(opened)
                    } catch (_: Exception) {
                        // Già chiusa.
                    }
                }
                val code = when {
                    e is Refused -> e.code
                    e is IOException && e.message?.contains("ENOSPC") == true -> "storage"
                    else -> "failed"
                }
                main.post { finish(code) }
            }
        }
    }

    private fun sessionParams(file: File) = PackageInstaller.SessionParams(
        PackageInstaller.SessionParams.MODE_FULL_INSTALL,
    ).apply {
        setAppPackageName(app.packageName)
        setSize(file.length())
        // Un'app che aggiorna sé stessa può farlo senza un'altra conferma: la
        // persona ha già toccato «Aggiorna». Se il telefono la vuole lo
        // stesso, arriva STATUS_PENDING_USER_ACTION.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            setRequireUserAction(
                PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED,
            )
        }
    }

    private fun statusIntent(id: Int): PendingIntent {
        // Modificabile: il sistema ci scrive l'esito. L'intent è per questo
        // pacchetto soltanto.
        val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else {
            0
        }
        return PendingIntent.getBroadcast(
            app,
            id,
            Intent(ACTION_STATUS).setPackage(app.packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or mutable,
        )
    }

    private fun listen() {
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = onStatus(intent)
        }
        receiver = r
        ContextCompat.registerReceiver(
            app,
            r,
            IntentFilter(ACTION_STATUS),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
    }

    private fun stopListening() {
        receiver?.let { app.unregisterReceiver(it) }
        receiver = null
    }

    private fun onStatus(intent: Intent) {
        // Solo la sessione di adesso: l'esito di una annullata prima arriva
        // anche dopo.
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        if (pending == null || id != sessionId) return
        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE,
        )
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                confirm = IntentCompat.getParcelableExtra(
                    intent,
                    Intent.EXTRA_INTENT,
                    Intent::class.java,
                )
                if (confirm == null) finish("failed") else if (resumed) showConfirm()
            }
            PackageInstaller.STATUS_SUCCESS -> finish(null)
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish("aborted")
            PackageInstaller.STATUS_FAILURE_CONFLICT -> finish("signature")
            PackageInstaller.STATUS_FAILURE_STORAGE -> finish("storage")
            PackageInstaller.STATUS_FAILURE_BLOCKED -> finish("blocked")
            PackageInstaller.STATUS_FAILURE_INVALID,
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE,
            -> finish("failed")
            else -> finish("failed")
        }
    }

    private fun showConfirm() {
        val intent = confirm ?: return
        confirm = null
        try {
            activity.startActivity(intent)
            confirming = true
        } catch (_: Exception) {
            finish("failed")
        }
    }

    /** Chiude l'installazione: [code] null è riuscita. */
    private fun finish(code: String?) {
        main.removeCallbacks(silentCancel)
        stopListening()
        confirm = null
        confirming = false
        val id = sessionId
        sessionId = -1
        val result = pending ?: return
        pending = null
        if (code == null) {
            result.success(null)
            return
        }
        app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().apply()
        if (id != -1) {
            try {
                app.packageManager.packageInstaller.abandonSession(id)
            } catch (_: Exception) {
                // Già chiusa dal sistema.
            }
        }
        result.error(code, null, null)
    }
}
