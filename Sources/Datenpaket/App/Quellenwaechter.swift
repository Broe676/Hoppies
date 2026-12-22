import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Beobachtet, ob jede Datenquelle noch Daten liefert.
/// Eine einzelne leere Liga ist normal (Sommerpause, neue Saison noch nicht angelegt) –
/// liefert eine Quelle aber mehrere Tage lang bei KEINER Liga etwas, hat sich vermutlich ihr Format oder ihre Adresse geändert.
/// Dann erscheint ein Hinweis unter Benachrichtigungen, mit dem Weg zur Lösung (Steuerdatei bzw. Einstellungen).
enum Quellenwaechter {
    /// Ab so vielen Tagen ohne einen einzigen Erfolg wird gemeldet
    static let tageBisHinweis: Double = 3

    /// Bekannte Quellen und ihr Name in den Hinweisen
    static let namen: [String: String] = [
        "openLigaDB": "OpenLigaDB",
        "openfootball": "openfootball",
        "fixtureDownload": "fixturedownload.com",
        "fupa": "FuPa (Kalender)",
        "fupaTorjaeger": "FuPa (Torjäger)",
        "wikipediaPokal": "Wikipedia (Pokale)",
        "wikipediaTabelle": "Wikipedia (Tabellen)",
        "wikipediaFakten": "Wikipedia (Fakten)"
    ]

    private struct Stand: Codable {
        var letzterErfolg: Date?
        /// Erster Fehlschlag seit dem letzten Erfolg
        var ersterFehlschlag: Date?
    }

    private static let schluessel = "quellenwaechter"

    private static var staende: [String: Stand] {
        get {
            UserDefaults.standard.data(forKey: schluessel)
                .flatMap { try? JSONDecoder().decode([String: Stand].self, from: $0) } ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: schluessel) }
    }

    /// Ergebnis eines Abrufs melden: `erfolg` = es kamen brauchbare Daten
    static func ergebnis(_ quelle: String, erfolg: Bool) {
        var alle = staende
        var stand = alle[quelle] ?? Stand()
        if erfolg {
            stand.letzterErfolg = .now
            stand.ersterFehlschlag = nil
            Systemmeldungen.shared.erledigt("quelle|" + quelle)
        } else {
            if stand.ersterFehlschlag == nil { stand.ersterFehlschlag = .now }
            if let seit = stand.ersterFehlschlag, Date.now.timeIntervalSince(seit) >= tageBisHinweis * 24 * 3600 {
                let name = namen[quelle] ?? quelle
                let tage = Int(Date.now.timeIntervalSince(seit) / (24 * 3600))
                Systemmeldungen.shared.melden(
                    "quelle|" + quelle, bereich: name,
                    text: String(localized: "\(name) liefert seit \(tage) Tagen keine Daten mehr. Vermutlich hat sich die Adresse oder das Format geändert. Lösung: Adresse in der Steuerdatei bzw. unter Einstellungen → Datenquellen anpassen oder die Quelle dort ausschalten. Bis dahin zeigt die App die zuletzt geladenen Daten."))
            }
        }
        alle[quelle] = stand
        staende = alle
    }

    /// Für die Anzeige in den Einstellungen: wann zuletzt erfolgreich
    static func letzterErfolg(_ quelle: String) -> Date? {
        staende[quelle]?.letzterErfolg
    }

    /// Hat die Quelle gerade Probleme? Erst wenn sie seit mindestens 3 Tagen bei KEINER Liga etwas geliefert hat –
    /// einzelne Ligen ohne Daten (Sommerpause, Seite noch nicht angelegt) sind normal und zählen nicht.
    static func gestoert(_ quelle: String) -> Bool {
        guard let seit = staende[quelle]?.ersterFehlschlag else { return false }
        return Date.now.timeIntervalSince(seit) >= tageBisHinweis * 24 * 3600
    }
}
