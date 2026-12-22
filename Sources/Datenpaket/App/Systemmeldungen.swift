import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// Hinweise der App an dich, z. B. wenn ein Spielplan bei FuPa nicht gefunden wurde.
/// Zu sehen unter Einstellungen → Systeminformationen. Ein Hinweis verschwindet, sobald es wieder klappt.
@Observable
final class Systemmeldungen {
    static let shared = Systemmeldungen()

    struct Meldung: Codable, Identifiable, Hashable {
        /// Eindeutig je Thema, z. B. „fupa|DE|Oberliga Hamburg“ – gleiche Meldungen ersetzen sich
        let id: String
        let bereich: String
        let text: String
        let datum: Date
        /// Schon in den Einstellungen angesehen? (optional, damit ältere gespeicherte Hinweise lesbar bleiben)
        var gelesen: Bool?
    }

    /// Noch nicht angesehene Hinweise – als rote Zahl am Tab „Einstellungen“
    var ungelesen: Int { meldungen.filter { $0.gelesen != true }.count }

    /// Alle Hinweise als gelesen markieren (beim Öffnen der Benachrichtigungen)
    func alleGelesen() {
        guard ungelesen > 0 else { return }
        meldungen = meldungen.map { var m = $0; m.gelesen = true; return m }
        speichern()
    }

    private(set) var meldungen: [Meldung] = []
    private static let schluessel = "systemmeldungen"

    private init() {
        if let daten = UserDefaults.standard.data(forKey: Self.schluessel),
           let gespeichert = try? JSONDecoder().decode([Meldung].self, from: daten) {
            meldungen = gespeichert
        }
    }

    /// Hinweis setzen (ersetzt einen älteren mit derselben Kennung)
    func melden(_ id: String, bereich: String, text: String) {
        // GitHub-Import aktiv: Hinweise einzelner Quellen sind ohne Bedeutung – nur Paket und Mitteilungen melden
        if Datenpaket.aktiv, !Self.beiPaketErlaubt(id) { return }
        // Gleicher Hinweis wie schon gelesen: nicht erneut als neu zählen
        let schonGelesen = meldungen.first { $0.id == id && $0.text == text }?.gelesen ?? false
        meldungen.removeAll { $0.id == id }
        meldungen.insert(Meldung(id: id, bereich: bereich, text: text, datum: .now, gelesen: schonGelesen), at: 0)
        speichern()
    }

    /// Hinweis entfernen, z. B. wenn es wieder klappt
    func erledigt(_ id: String) {
        guard meldungen.contains(where: { $0.id == id }) else { return }
        meldungen.removeAll { $0.id == id }
        speichern()
    }

    /// Diese Hinweise erscheinen auch beim GitHub-Import: Probleme mit dem Paket und Mitteilungen der Steuerdatei
    private static func beiPaketErlaubt(_ id: String) -> Bool {
        id.hasPrefix("datenpaket") || id == "steuerdatei|hinweis"
    }

    /// Hinweise der einzelnen Quellen entfernen (nach einem erfolgreichen Import des GitHub-Datenpakets)
    func quellenMeldungenEntfernen() {
        let vorher = meldungen.count
        meldungen.removeAll { !Self.beiPaketErlaubt($0.id) }
        if meldungen.count != vorher { speichern() }
    }

    func alleEntfernen() {
        meldungen.removeAll()
        speichern()
    }

    private func speichern() {
        if let daten = try? JSONEncoder().encode(meldungen) { UserDefaults.standard.set(daten, forKey: Self.schluessel) }
    }
}
