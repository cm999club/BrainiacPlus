// swift-tools-version: 6.0
//
// BrainiacPlus per iPhone — il telefono come porta d'ingresso di BrainiacPlus.
//
// Due moduli, divisi apposta:
// - BrainiacLink: il protocollo (link del QR, messaggi, PCM, backoff,
//   registro della conversazione). Solo Foundation: compila e si testa su
//   Linux con `swift test`, contro le fixture condivise col desktop.
// - BrainiacPlus: l'app SwiftUI. Usa framework Apple (AVFoundation, UIKit,
//   Security) e si compila solo con l'SDK iOS (`xtool setup`). Su Linux
//   ogni suo file è dentro `#if canImport(UIKit)`, quindi il modulo è vuoto.
import PackageDescription

let package = Package(
    name: "BrainiacPlus",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // Il prodotto che xtool impacchetta come app (vedi xtool.yml).
        .library(name: "BrainiacPlus", targets: ["BrainiacPlus"]),
    ],
    targets: [
        .target(name: "BrainiacLink"),
        .target(
            name: "BrainiacPlus",
            dependencies: ["BrainiacLink"],
            // Le copertine, «lei» e i loghi dei modelli.
            resources: [.process("Art")]
        ),
        .testTarget(
            name: "BrainiacLinkTests",
            dependencies: ["BrainiacLink"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
