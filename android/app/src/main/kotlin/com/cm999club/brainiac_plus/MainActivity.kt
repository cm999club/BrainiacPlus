package com.cm999club.brainiac_plus

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.view.WindowManager
import java.util.Locale
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var mic: MicStreamer? = null

    // Gli aggiornamenti dell'APK dei tester; nella build per Play non può
    // installare niente (gli manca il permesso).
    private var updates: AppUpdateInstaller? = null

    // La voce del telefono per le risposte del Core: il motore TTS di
    // sistema, inizializzato pigramente e in italiano quando possibile.
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    // Una risposta Flutter per frase in corso: «speak» risponde quando la
    // frase è finita (o interrotta), così il telefono sa quando riaprire il
    // microfono senza sentire la propria voce.
    private val pendingSpeech = mutableMapOf<String, MethodChannel.Result>()
    private var utteranceSeq = 0

    private fun finishSpeech(id: String?) {
        if (id == null) return
        runOnUiThread { pendingSpeech.remove(id)?.success(null) }
    }

    private fun ensureTts(onReady: () -> Unit, onUnavailable: () -> Unit) {
        val existing = tts
        if (existing != null) {
            // Ancora in avvio o fallito: niente voce, e chi aspetta lo sa
            // subito invece di restare appeso.
            if (ttsReady) onReady() else onUnavailable()
            return
        }
        tts = TextToSpeech(this) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
            if (ttsReady) {
                tts?.language = Locale.ITALIAN
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) = finishSpeech(utteranceId)
                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) = finishSpeech(utteranceId)
                    override fun onError(utteranceId: String?, errorCode: Int) =
                        finishSpeech(utteranceId)
                    override fun onStop(utteranceId: String?, interrupted: Boolean) =
                        finishSpeech(utteranceId)
                })
                onReady()
            } else {
                onUnavailable()
            }
        }
    }

    // Il deep link di appaiamento (brainiacplus://…). Ad app fredda arriva
    // nell'intent di lancio prima che Dart esista: resta qui finché Flutter
    // non lo ritira con takeLink. Ad app calda passa dal sink.
    private var pendingLink: String? = null
    private var linkSink: EventChannel.EventSink? = null

    // Il testo condiviso dal foglio di condivisione di Android: si ritira una
    // volta col canale («takeShare»), come il link.
    private var pendingShare: String? = null

    // La scansione via foto attraversa un'altra Activity: la risposta a
    // Flutter va tenuta in sospeso finché la fotocamera non torna.
    private var pendingScan: MethodChannel.Result? = null

    private companion object {
        const val REQUEST_QR_SCAN = 4711
    }

    // La rotta iniziale è sempre la home, qualunque intent abbia aperto
    // l'app. Flutter la prenderebbe dall'intent: dai dati di un VIEW (il link
    // brainiacmic:// diventava la rotta «/?host=…» e finiva sulla schermata
    // di errore) o dall'extra «route», che ogni app può mettere lanciando
    // questa Activity, che è esportata. Il link viaggia solo sul canale;
    // nessun intent sceglie la schermata.
    override fun getInitialRoute(): String = "/"

    // Lo stesso ad app aperta. Il deep linking di Flutter è acceso se nessuno
    // lo spegne: a ogni nuovo intent VIEW il motore spingerebbe i dati come
    // rotta, e «brainiacmic://x/dashboard» da un'altra app, da una pagina web
    // o da un QR aprirebbe la plancia del PC sopra la faccia telefono.
    override fun shouldHandleDeeplinking(): Boolean = false

    // FlutterActivity legge lo sfondo dall'extra «background_mode» di chi
    // lancia, e un valore che non conosce chiude l'app all'avvio. Lo sfondo è
    // sempre opaco: nessun intent lo sceglie.
    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.opaque

    // Gli altri extra che FlutterActivity legge da chi lancia, fissati per la
    // stessa ragione. Gli argomenti del punto d'ingresso arrivano al main()
    // di Dart: «multi_window» lì apre un pannello del PC (in debug e profile
    // il motore li accetta da ogni app). Un motore in cache che non esiste
    // chiude l'app all'avvio, e un motore lasciato vivo sopravvive
    // all'Activity.
    override fun getDartEntrypointArgs(): List<String>? = null

    override fun getDartEntrypointFunctionName(): String = "main"

    override fun getCachedEngineId(): String? = null

    override fun getCachedEngineGroupId(): String? = null

    override fun shouldDestroyEngineWithHost(): Boolean = true

    // Un avvio vero, non il sistema che ricrea l'Activity o la riapre dai
    // recenti: lì l'intent è quello di prima, e un link o un testo condiviso
    // già ritirati tornerebbero una seconda volta.
    private var restored = false

    override fun onCreate(savedInstanceState: Bundle?) {
        restored = savedInstanceState != null
        super.onCreate(savedInstanceState)
    }

    private fun isFreshLaunch(intent: Intent?): Boolean {
        if (restored || intent == null) return false
        return (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0
    }

    // Solo il link di appaiamento: i dati di un intent con un altro schema
    // non entrano nel canale. brainiacmic è lo schema di prima del
    // 2026-12-16: lo scrive ancora un computer non aggiornato.
    private val pairingSchemes = setOf("brainiacplus", "brainiacmic")

    private fun pairingLink(intent: Intent?): String? =
        intent?.data?.takeIf { it.scheme in pairingSchemes }?.toString()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        mic = MicStreamer(this, flutterEngine.dartExecutor.binaryMessenger)
        updates = AppUpdateInstaller(this, flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "brainiac/phone")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeLink" -> {
                        result.success(pendingLink)
                        pendingLink = null
                    }
                    "takeShare" -> {
                        result.success(pendingShare)
                        pendingShare = null
                    }
                    // Il nome del telefono, come default onesto per «Nome di
                    // questo telefono»: meglio "Pixel 8" che "telefono".
                    "deviceName" -> result.success(Build.MODEL)
                    // Scanner QR in-app (Play Services): la UI la mette il
                    // sistema, l'app non chiede mai il permesso fotocamera.
                    "scanQr" -> {
                        // Una sola strada su ogni dispositivo: lo scanner
                        // dell'app. Niente Play Services (assenti su Huawei)
                        // e niente rimbalzo all'app fotocamera, che scatta
                        // foto per le persone e non per i codici.
                        if (pendingScan != null) {
                            result.success(null)
                        } else {
                            pendingScan = result
                            startActivityForResult(
                                Intent(this, QrScannerActivity::class.java),
                                REQUEST_QR_SCAN,
                            )
                        }
                    }
                    "speak" -> {
                        val text = call.argument<String>("text") ?: ""
                        val id = "core-reply-${++utteranceSeq}"
                        ensureTts(
                            onReady = {
                                pendingSpeech[id] = result
                                val queued = tts?.speak(
                                    text,
                                    TextToSpeech.QUEUE_FLUSH,
                                    null,
                                    id,
                                )
                                if (queued != TextToSpeech.SUCCESS) finishSpeech(id)
                            },
                            onUnavailable = { result.success(null) },
                        )
                    }
                    "stopSpeak" -> {
                        tts?.stop()
                        result.success(null)
                    }
                    // Mentre il telefono trasmette è un microfono in servizio:
                    // lo schermo che si spegne a metà frase chiuderebbe la
                    // conversazione senza dirlo.
                    "keepScreenOn" -> {
                        val on = call.argument<Boolean>("on") ?: false
                        runOnUiThread {
                            if (on) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "brainiac/phone/links")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: EventChannel.EventSink) {
                    linkSink = sink
                }

                override fun onCancel(args: Any?) {
                    linkSink = null
                }
            })

        if (isFreshLaunch(intent)) {
            pendingLink = pairingLink(intent) ?: pendingLink
            pendingShare = sharedText(intent) ?: pendingShare
        }
    }

    // Solo testo semplice, tagliato: un file o un'immagine non entrano qui.
    private fun sharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        if (intent.type != "text/plain") return null
        // EXTRA_TEXT è un CharSequence: un testo con stile non è una String.
        return intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.take(8000)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_QR_SCAN) return
        val result = pendingScan ?: return
        pendingScan = null

        when (resultCode) {
            Activity.RESULT_OK ->
                result.success(data?.getStringExtra(QrScannerActivity.EXTRA_RESULT))
            QrScannerActivity.RESULT_NO_PERMISSION ->
                result.error("no_camera_permission", "permesso fotocamera negato", null)
            QrScannerActivity.RESULT_NO_CAMERA ->
                result.error("no_camera", "nessuna fotocamera disponibile", null)
            // Annullato: nessun dramma, nessun errore.
            else -> result.success(null)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        sharedText(intent)?.let { pendingShare = it }
        val link = pairingLink(intent) ?: return
        val sink = linkSink
        if (sink != null) sink.success(link) else pendingLink = link
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        mic?.onPermissionResult(requestCode, grantResults)
    }

    override fun onResume() {
        super.onResume()
        updates?.onResume()
    }

    override fun onPause() {
        updates?.onPause()
        super.onPause()
    }

    override fun onDestroy() {
        updates?.dispose()
        updates = null
        // The microphone must not outlive the screen that opened it.
        mic?.dispose()
        mic = null
        tts?.shutdown()
        tts = null
        pendingSpeech.values.forEach { it.success(null) }
        pendingSpeech.clear()
        super.onDestroy()
    }
}
