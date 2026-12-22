// swift-tools-version: 6.2
import PackageDescription

/// Erzeugt das GroundHoppies-Datenpaket (ZIP mit Spielplänen, Tabellen, Fakten und Prüfbericht).
/// Läuft auf GitHub (Ubuntu-Rechner, für öffentliche Repositories kostenlos) und lokal auf dem Mac:
///   ./erzeugen.sh <Zielordner>
let package = Package(
    name: "Datenpaket",
    platforms: [.macOS(.v15)],
    targets: [
        // zlib zum Entpacken des bisherigen Pakets – nur unter Linux nötig (auf dem Mac erledigt das Foundation)
        .systemLibrary(name: "CZlib", path: "Sources/CZlib"),
        .executableTarget(
            name: "Datenpaket",
            dependencies: [.target(name: "CZlib", condition: .when(platforms: [.linux]))],
            path: "Sources/Datenpaket",
            resources: [.process("Ressourcen")],
            swiftSettings: [
                // Wie in der App: alles läuft standardmäßig auf dem Haupt-Actor, Swift-5-Sprachmodus
                .defaultIsolation(MainActor.self),
                .swiftLanguageMode(.v5),
                .define("DATENPAKET_GENERATOR")
            ]
        )
    ]
)
