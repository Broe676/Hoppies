#if os(Linux)
import Foundation

// Kleinigkeiten, die Foundation auf Apple-Systemen kennt, unter Linux aber (noch) nicht.

extension URL {
    /// Wie auf dem Mac: ~/Library/Application Support → unter Linux ~/.local/share
    static var applicationSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// Wie auf dem Mac: ~/Library/Caches → unter Linux ~/.cache
    static var cachesDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
}

extension String {
    /// Der Generator braucht keine Übersetzungen – die Texte bleiben deutsch (wie im Datenpaket erwartet)
    init(localized text: String) {
        self = text
    }
}
#endif

#if os(Linux)
extension URL {
    /// Freigaben für Dateien aus anderen Apps gibt es unter Linux nicht
    func startAccessingSecurityScopedResource() -> Bool { false }
    func stopAccessingSecurityScopedResource() {}
}
#endif
