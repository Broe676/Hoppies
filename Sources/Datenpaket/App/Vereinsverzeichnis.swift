import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Bequemer Zugriff auf das Vereinsverzeichnis.
/// Die Daten selbst liegen in `VereinsDaten` und werden regelmäßig aktualisiert.
enum Vereinsverzeichnis {

    /// Alle Vereine aller Länder
    static var alle: [Verein] {
        VereinsDaten.shared.vereine
    }

    /// Findet einen Verein anhand seines Namens, z. B. "Borussia Dortmund"
    static func verein(_ name: String) -> Verein? {
        let bereinigt = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bereinigt.isEmpty else { return nil }
        return VereinsDaten.shared.verein(bereinigt)
    }
}
