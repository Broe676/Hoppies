import Foundation

/// Eingebaute Dateien des Generators (Vereinsverzeichnis, CSV-Spielpläne) – liegen im Ressourcen-Bündel des Programms.
/// Ersetzt beim Kopieren der App-Dateien `Bundle.main.urls(forResourcesWithExtension:…)`, das unter Linux anders arbeitet.
enum GeneratorRessourcen {
    static func urls(endung: String) -> [URL]? {
        guard let ordner = Bundle.module.resourceURL,
              let inhalt = try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil) else { return nil }
        return inhalt.filter { $0.pathExtension.lowercased() == endung.lowercased() }
    }
}
