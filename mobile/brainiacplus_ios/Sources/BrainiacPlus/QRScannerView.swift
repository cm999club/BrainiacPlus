// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import AVFoundation
import BrainiacLink
import SwiftUI
import UIKit

/// Lo scanner del QR del computer: fotocamera posteriore, solo codici QR,
/// e consegna solo un link di BrainiacPlus (gli altri QR producono un
/// suggerimento, non un errore).
struct QRScannerView: UIViewControllerRepresentable {
    let onLink: @MainActor (String) -> Void
    let onProblem: @MainActor (String) -> Void

    func makeUIViewController(context: Context) -> ScannerViewController {
        ScannerViewController(onLink: onLink, onProblem: onProblem)
    }

    func updateUIViewController(_ controller: ScannerViewController, context: Context) {}
}

/// L'AVCaptureSession non è Sendable ma va avviata fuori dal main thread
/// (`startRunning` blocca): la scatola la porta sulla coda dedicata, che è
/// l'unica a toccarla dopo la configurazione.
private final class CaptureBox: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.cm999club.brainiacplus.capture")

    func start() {
        queue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }
}

final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let onLink: @MainActor (String) -> Void
    private let onProblem: @MainActor (String) -> Void
    private let box = CaptureBox()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    /// Tiene dritta l'immagine quando si gira l'iPad (l'iPhone resta in
    /// verticale). Il QR si legge comunque, ma inquadrare di lato confonde.
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationWatch: NSKeyValueObservation?
    private var configured = false
    private var delivered = false
    private var lastIgnored: String?

    init(onLink: @escaping @MainActor (String) -> Void, onProblem: @escaping @MainActor (String) -> Void) {
        self.onLink = onLink
        self.onProblem = onProblem
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) non usato")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Task { await configure() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if configured { box.start() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        box.stop()
    }

    private func configure() async {
        var status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            status = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        }
        guard status == .authorized else {
            onProblem(
                "Serve la fotocamera per leggere il QR: concedila in Impostazioni → BrainiacPlus → Fotocamera. "
                    + "Oppure chiudi e scrivi indirizzo e invito a mano."
            )
            return
        }

        let session = box.session
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            onProblem("Non riesco ad aprire la fotocamera. Chiudi e scrivi indirizzo e invito a mano.")
            return
        }

        session.beginConfiguration()
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            onProblem("Questa fotocamera non legge i QR. Chiudi e scrivi indirizzo e invito a mano.")
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        session.commitConfiguration()

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.addSublayer(preview)
        previewLayer = preview
        followRotation(of: device, preview)

        configured = true
        box.start()
    }

    private func followRotation(of device: AVCaptureDevice, _ preview: AVCaptureVideoPreviewLayer) {
        let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
        self.rotation = rotation
        rotationWatch = rotation.observe(
            \.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]
        ) { [weak self] _, _ in
            Task { @MainActor in self?.levelPreview() }
        }
    }

    private func levelPreview() {
        guard let angle = rotation?.videoRotationAngleForHorizonLevelPreview,
              let connection = previewLayer?.connection,
              connection.isVideoRotationAngleSupported(angle)
        else { return }
        connection.videoRotationAngle = angle
    }

    /// Chiamato sulla coda principale (vedi `setMetadataObjectsDelegate`).
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let values = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        guard let value = values.first else { return }
        MainActor.assumeIsolated {
            self.received(value)
        }
    }

    private func received(_ value: String) {
        guard !delivered else { return }
        if PairingLink.parse(value) != nil {
            delivered = true
            box.stop()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onLink(value)
        } else if value != lastIgnored {
            lastIgnored = value
            onProblem(LinkCopy.notALink)
        }
    }
}
#endif
