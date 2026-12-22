import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Führt rechenintensive Arbeit (z. B. das Auswerten großer Webseiten) abseits des Bildschirm-Threads aus.
/// Die App ist standardmäßig an den Haupt-Thread gebunden; ohne diesen Umweg würde sie beim Abgleich ruckeln.
/// Alles, was in `arbeit` aufgerufen wird, muss `nonisolated` sein (reine Berechnung ohne geteilten Zustand).
nonisolated enum Hintergrund {
    @concurrent
    static func ausfuehren<T: Sendable>(_ arbeit: @escaping @Sendable () -> T) async -> T {
        arbeit()
    }
}
