import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Wie sich die App bei Webseiten vorstellt (Kopfzeile „User-Agent“).
/// Wikimedia verlangt darin eine Kontaktmöglichkeit, sonst werden Abrufe gedrosselt.
enum AppKennung {
    /// Support-Adresse der App (eigens dafür angelegt) – Kontakt für Betreiber der Datenquellen
    /// und Nutzer (Einstellungen → Quellen & Lizenzen)
    nonisolated static let kontakt = ProcessInfo.processInfo.environment["DATENPAKET_KONTAKT"] ?? ""

    /// z. B. „GroundHoppies/1.0 (iOS-App; support@…)“
    nonisolated static var userAgent: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let zusatz = kontakt.isEmpty ? "private iOS-App" : "iOS-App; \(kontakt)"
        return "GroundHoppies/\(version) (\(zusatz))"
    }
}
