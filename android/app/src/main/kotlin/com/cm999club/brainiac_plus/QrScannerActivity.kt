package com.cm999club.brainiac_plus

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.camera.core.CameraSelector
import androidx.camera.core.DynamicRange
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.common.InputImage
import java.util.concurrent.Executors

/// Lo scanner del QR di appaiamento, dentro l'app.
///
/// Perché non l'app fotocamera di sistema: quella scatta foto pensate per le
/// persone — mette a fuoco sui volti, comprime, a volte ruota — e sul tablet
/// Huawei il QR non veniva riconosciuto. Qui i frame vanno diretti al
/// decodificatore, a piena risoluzione, dieci volte al secondo.
///
/// Nessun frame viene salvato: vivono in memoria il tempo di una lettura.
class QrScannerActivity : ComponentActivity() {
    private val executor = Executors.newSingleThreadExecutor()
    private var delivered = false
    private var cameras: List<CameraSelector> = emptyList()
    private var current = 0

    companion object {
        const val EXTRA_RESULT = "qr"
        const val RESULT_NO_PERMISSION = 42

        /// Nessuna fotocamera che si lasci accendere: succede sui tablet con
        /// la sola frontale, sugli emulatori e quando un'altra app la tiene
        /// occupata. Va DETTO, non nascosto chiudendo lo schermo in silenzio.
        const val RESULT_NO_CAMERA = 43
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_qr_scanner)

        findViewById<android.view.View>(R.id.qr_close).setOnClickListener {
            setResult(Activity.RESULT_CANCELED)
            finish()
        }

        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
            == PackageManager.PERMISSION_GRANTED
        ) {
            startCamera()
        } else {
            askCamera.launch(Manifest.permission.CAMERA)
        }
    }

    private val askCamera = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) {
            startCamera()
        } else {
            // Un no è una risposta, non un errore: lo schermo che l'ha
            // chiesto si chiude e la via manuale resta.
            setResult(RESULT_NO_PERMISSION)
            finish()
        }
    }

    private fun startCamera() {
        val previewView = findViewById<PreviewView>(R.id.qr_preview)
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            val provider = future.get()
            val preview = Preview.Builder()
                // SDR esplicito: alcune fotocamere (emulatori, e certi
                // dispositivi con HDR dichiarato male) espongono profili che
                // CameraX non sa mappare e il binding esplode. Un QR non ha
                // bisogno di gamma dinamica estesa.
                .setDynamicRange(DynamicRange.SDR)
                .build()
                .also { it.setSurfaceProvider(previewView.surfaceProvider) }
            val options = BarcodeScannerOptions.Builder()
                .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
                .build()
            val scanner = BarcodeScanning.getClient(options)

            val analysis = ImageAnalysis.Builder()
                // Solo l'ultimo frame conta: accodarli aggiungerebbe ritardo
                // fra quello che inquadri e quello che l'app legge.
                .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                .build()
            analysis.setAnalyzer(executor) { proxy -> analyze(scanner, proxy) }

            // La posteriore quando c'è; altrimenti la frontale — su molti
            // tablet è l'unica, e inquadrare lo schermo del computer con la
            // frontale funziona benissimo.
            val candidates = listOfNotNull(
                CameraSelector.DEFAULT_BACK_CAMERA.takeIf {
                    provider.hasCameraSafely(it)
                },
                CameraSelector.DEFAULT_FRONT_CAMERA.takeIf {
                    provider.hasCameraSafely(it)
                },
            )
            if (candidates.isEmpty()) {
                setResult(RESULT_NO_CAMERA)
                finish()
                return@addListener
            }
            cameras = candidates
            bind(provider, preview, analysis)

            // Il cambio fotocamera compare solo se ce n'è più di una: un
            // bottone che non fa niente è peggio di un bottone assente.
            findViewById<android.view.View>(R.id.qr_switch).apply {
                visibility =
                    if (candidates.size > 1) android.view.View.VISIBLE
                    else android.view.View.GONE
                setOnClickListener {
                    current = (current + 1) % cameras.size
                    bind(provider, preview, analysis)
                }
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun ProcessCameraProvider.hasCameraSafely(
        selector: CameraSelector,
    ): Boolean = try {
        hasCamera(selector)
    } catch (e: Exception) {
        false
    }

    private fun bind(
        provider: ProcessCameraProvider,
        preview: Preview,
        analysis: ImageAnalysis,
    ) {
        try {
            provider.unbindAll()
            provider.bindToLifecycle(this, cameras[current], preview, analysis)
        } catch (e: Exception) {
            // Una fotocamera che rifiuta di accendersi è una cosa da dire.
            setResult(RESULT_NO_CAMERA)
            finish()
        }
    }

    @OptIn(ExperimentalGetImage::class)
    private fun analyze(
        scanner: com.google.mlkit.vision.barcode.BarcodeScanner,
        proxy: androidx.camera.core.ImageProxy,
    ) {
        val media = proxy.image
        if (media == null || delivered) {
            proxy.close()
            return
        }
        val image = InputImage.fromMediaImage(
            media,
            proxy.imageInfo.rotationDegrees,
        )
        scanner.process(image)
            .addOnSuccessListener { codes ->
                val value = codes.firstNotNullOfOrNull { it.rawValue }
                if (value != null && !delivered) {
                    delivered = true
                    setResult(
                        Activity.RESULT_OK,
                        Intent().putExtra(EXTRA_RESULT, value),
                    )
                    finish()
                }
            }
            .addOnCompleteListener { proxy.close() }
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }
}
