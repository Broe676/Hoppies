// swift-tools-version: 6.2
import PackageDescription

/// Erzeugt das GroundHoppies-Datenpaket (ZIP mit Spielplänen, Tabellen, Fakten und Prüfbericht).
/// Läuft auf GitHub (macOS-Rechner, für öffentliche Repositories kostenlos) und lokal auf dem Mac:
///   swift run -c release Datenpaket <Zielordner>
let package = Package(
    name: "Datenpaket",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Datenpaket",
            path: "Sources/Datenpaket",
            swiftSettings: [
                // Wie in der App: alles läuft standardmäßig auf dem Haupt-Actor, Swift-5-Sprachmodus
                .defaultIsolation(MainActor.self),
                .swiftLanguageMode(.v5),
                .define("DATENPAKET_GENERATOR")
            ]
        )
    ]
)
