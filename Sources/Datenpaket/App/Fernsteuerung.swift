import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// Die Datenquellen der App mit ihren Adressvorlagen.
/// Jede Adresse lässt sich ändern, ohne die App neu hochzuladen – über die Steuerdatei (GitHub) oder in den Einstellungen.
nonisolated enum Datenquelle: String, CaseIterable, Identifiable, Sendable {
    case openLigaDB, openfootball, fixtureDownload, fupaLigaseite, fupaKalender, wikipedia

    var id: String { rawValue }

    var titel: String {
        switch self {
        case .openLigaDB: "OpenLigaDB"
        case .openfootball: "openfootball (GitHub)"
        case .fixtureDownload: "fixturedownload.com"
        case .fupaLigaseite: String(localized: "FuPa – Ligaseite")
        case .fupaKalender: String(localized: "FuPa – Mannschaftskalender")
        case .wikipedia: "Wikipedia"
        }
    }

    /// Eingebaute Standard-Adresse (gilt, wenn weder Steuerdatei noch Einstellungen etwas anderes sagen)
    var standard: String {
        switch self {
        case .openLigaDB: "https://api.openligadb.de"
        case .openfootball: "https://raw.githubusercontent.com/openfootball/football.json/master/{pfad}.json"
        case .fixtureDownload: "https://fixturedownload.com/feed/json/{kennung}"
        case .fupaLigaseite: "https://www.fupa.net/league/{liga}/standing"
        case .fupaKalender: "https://api.fupa.net/v1/teams/{team}/matches.ics"
        case .wikipedia: "https://{wiki}.wikipedia.org/w/index.php"
        }
    }

    /// Welche Platzhalter die Adresse enthalten muss
    var platzhalter: String {
        switch self {
        case .openLigaDB: String(localized: "Grundadresse ohne Platzhalter")
        case .openfootball: "{pfad} = z. B. 2026-27/en.1"
        case .fixtureDownload: "{kennung} = z. B. efl-league-one-2026"
        case .fupaLigaseite: "{liga} = z. B. oberliga-niedersachsen"
        case .fupaKalender: "{team} = z. B. tus-bersenbrueck-m1-2026-27"
        case .wikipedia: "{wiki} = de oder en"
        }
    }

    /// Schalter, mit dem die Quelle ein- und ausgeschaltet wird (beide FuPa-Adressen gehören zu „fupa“)
    var schalter: String {
        switch self {
        case .fupaLigaseite, .fupaKalender: "fupa"
        default: rawValue
        }
    }

    /// Alle Schalter in Anzeigereihenfolge
    static let alleSchalter = ["openLigaDB", "openfootball", "fixtureDownload", "fupa", "wikipedia"]

    static func schalterTitel(_ schalter: String) -> String {
        schalter == "fupa" ? "FuPa" : Datenquelle(rawValue: schalter)?.titel ?? schalter
    }
}

/// Inhalt der Steuerdatei (JSON auf GitHub). Alle Felder sind freiwillig – was fehlt, bleibt beim Standard.
/// Beispiel siehe ~/GroundHoppies-Arbeitsdaten/github/steuerdatei.json
nonisolated struct Steuerdatei: Codable, Sendable {
    /// Laufende Nummer – nur zur Anzeige („Version 3 vom 04.12.2026“)
    var version: Int?
    var stand: String?
    /// Nachricht an alle Nutzer, erscheint unter Benachrichtigungen (z. B. „FuPa ist gerade gestört“)
    var hinweis: String?
    /// Adressvorlagen je Datenquelle (Schlüssel wie in `Datenquelle`, z. B. „fupaKalender“)
    var adressen: [String: String]?
    /// Abgeschaltete Quellen (z. B. ["fixtureDownload"]) – die App nimmt dann die nächste Quelle
    var quellenAus: [String]?
    /// OpenLigaDB-Kürzel je Liga oder Pokal, z. B. {"EU|Europa League": "uel2027"}
    var openLigaDB: [String: String]?
    /// fixturedownload-Kennung (ohne Jahr) je Liga, z. B. {"GB-ENG|League One": "efl-league-one"}
    var fixtureDownload: [String: String]?
    /// Wikipedia-Seitentitel je Liga oder Pokal mit Platzhalter {saison} bzw. {jahr},
    /// z. B. {"BE|Jupiler Pro League": "Division 1A {saison}"} – wichtig, wenn eine Liga umbenannt wird
    var wikipediaTitel: [String: String]?
    /// Zusätzliche Ligen, die die App noch nicht kennt (Vereine kommen beim nächsten wöchentlichen Liga-Abgleich)
    var zusatzLigen: [ZusatzLiga]?

    struct ZusatzLiga: Codable, Sendable {
        let land: String
        let stufe: Int
        let liga: String
        let wiki: String
        let titelMuster: String
        var abschnitt: String?
        var kalenderjahr: Bool?
    }
}

/// Lädt die Steuerdatei und beantwortet, welche Adresse, welches Kürzel und welcher Schalter gerade gilt.
/// Reihenfolge: eigener Wert in den Einstellungen → Steuerdatei → eingebauter Standard.
/// Alles liegt in UserDefaults, damit es auch aus der Hintergrund-Auswertung heraus gelesen werden kann.
@Observable
final class Fernsteuerung {
    static let shared = Fernsteuerung()

    /// Eingebaute Adresse der Steuerdatei. Leer, bis das GitHub-Repository angelegt ist –
    /// dann z. B. "https://raw.githubusercontent.com/BENUTZERNAME/groundhoppies-daten/main/steuerdatei.json"
    nonisolated static let standardAdresse = ""

    private(set) var letzterAbruf: Date? = UserDefaults.standard.object(forKey: "fern.abruf") as? Date
    private(set) var fehler: String?
    private(set) var laedt = false
    /// Zuletzt geladene Steuerdatei (für die Anzeige)
    private(set) var aktuell: Steuerdatei? = Fernsteuerung.gespeicherte()

    private init() {
        altesUebernehmen()
    }

    // MARK: - Adresse der Steuerdatei

    var steuerdateiAdresse: String {
        get {
            // Ohne eigene Angabe: die Steuerdatei auf derselben GitHub-Seite wie das Datenpaket
            if let eigene = UserDefaults.standard.string(forKey: "fern.steuerdateiAdresse") { return eigene }
            let paket = Datenpaket.adresse
            return paket.isEmpty ? Self.standardAdresse : paket + Datenpaket.steuerdateiPfad
        }
        set {
            let bereinigt = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(bereinigt == Self.standardAdresse ? nil : bereinigt, forKey: "fern.steuerdateiAdresse")
        }
    }

    // MARK: - Laden

    /// Lädt die Steuerdatei (im nächtlichen Abgleich und auf Knopfdruck). Ohne Adresse passiert nichts.
    /// Klappt es nicht, bleiben die zuletzt geladenen Werte gültig.
    func laden() async {
        guard let url = URL(string: steuerdateiAdresse), url.scheme == "https", !laedt else { return }
        laedt = true
        defer { laedt = false }
        var anfrage = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (daten, antwort) = try await URLSession.shared.data(for: anfrage)
            guard (antwort as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let datei = try JSONDecoder().decode(Steuerdatei.self, from: daten)
            uebernehmen(datei, roh: daten)
            fehler = nil
            Systemmeldungen.shared.erledigt("steuerdatei|fehler")
        } catch {
            fehler = error.localizedDescription
            Systemmeldungen.shared.melden("steuerdatei|fehler", bereich: String(localized: "Steuerdatei"),
                                          text: String(localized: "Die Steuerdatei konnte nicht geladen werden – es gelten die zuletzt geladenen Werte. (\(error.localizedDescription))"))
        }
    }

    private func uebernehmen(_ datei: Steuerdatei, roh: Data) {
        let speicher = UserDefaults.standard
        speicher.set(roh, forKey: "fern.datei")
        speicher.set(Date.now, forKey: "fern.abruf")
        letzterAbruf = .now
        aktuell = datei
        Self.datei = datei
        Self.zusatzLigenCache = datei.zusatzLigen ?? []
        // Nachricht an alle Nutzer
        if let hinweis = datei.hinweis, !hinweis.isEmpty {
            Systemmeldungen.shared.melden("steuerdatei|hinweis", bereich: String(localized: "Mitteilung"), text: hinweis)
        } else {
            Systemmeldungen.shared.erledigt("steuerdatei|hinweis")
        }
    }

    nonisolated private static func gespeicherte() -> Steuerdatei? {
        UserDefaults.standard.data(forKey: "fern.datei").flatMap { try? JSONDecoder().decode(Steuerdatei.self, from: $0) }
    }

    /// Früher gab es nur die zwei FuPa-Adressen in den Einstellungen – einmalig übernehmen
    private func altesUebernehmen() {
        let speicher = UserDefaults.standard
        for (alt, quelle) in [("fupaLigaseite", Datenquelle.fupaLigaseite), ("fupaKalender", .fupaKalender)] {
            if let wert = speicher.string(forKey: alt), !wert.isEmpty {
                Self.eigeneAdresseSetzen(wert, fuer: quelle)
            }
            speicher.removeObject(forKey: alt)
        }
    }

    // MARK: - Abfragen (von überall, auch im Hintergrund)

    /// Steuerdatei aus dem Speicher – einmal gelesen und gemerkt (wird nach jedem Laden erneuert).
    /// Geschrieben wird nur auf dem Haupt-Thread und selten (nach dem Laden), gelesen auch im Hintergrund.
    nonisolated(unsafe) private static var datei: Steuerdatei? = gespeicherte()

    /// Gültige Adressvorlage einer Quelle
    nonisolated static func adresse(_ quelle: Datenquelle) -> String {
        eigeneAdresse(quelle) ?? datei?.adressen?[quelle.rawValue].flatMap { $0.isEmpty ? nil : $0 } ?? quelle.standard
    }

    /// Adresse aus der Steuerdatei (ohne eigenen Wert) – zur Anzeige als Platzhalter
    nonisolated static func adresseOhneEigene(_ quelle: Datenquelle) -> String {
        datei?.adressen?[quelle.rawValue].flatMap { $0.isEmpty ? nil : $0 } ?? quelle.standard
    }

    nonisolated static func eigeneAdresse(_ quelle: Datenquelle) -> String? {
        (UserDefaults.standard.dictionary(forKey: "eigen.adressen") as? [String: String])?[quelle.rawValue]
    }

    nonisolated static func eigeneAdresseSetzen(_ wert: String?, fuer quelle: Datenquelle) {
        var alle = (UserDefaults.standard.dictionary(forKey: "eigen.adressen") as? [String: String]) ?? [:]
        let bereinigt = wert?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        alle[quelle.rawValue] = bereinigt.isEmpty || bereinigt == adresseOhneEigene(quelle) ? nil : bereinigt
        UserDefaults.standard.set(alle, forKey: "eigen.adressen")
    }

    /// Ist eine Quelle eingeschaltet? (eigener Schalter vor Steuerdatei; Standard: an)
    nonisolated static func aktiv(_ schalter: String) -> Bool {
        if let eigen = (UserDefaults.standard.dictionary(forKey: "eigen.schalter") as? [String: Bool])?[schalter] { return eigen }
        return !(datei?.quellenAus ?? []).contains(schalter)
    }

    /// Eigener Schalter (nil = wie die Steuerdatei)
    nonisolated static func eigenerSchalter(_ schalter: String) -> Bool? {
        (UserDefaults.standard.dictionary(forKey: "eigen.schalter") as? [String: Bool])?[schalter]
    }

    nonisolated static func schalterSetzen(_ wert: Bool?, fuer schalter: String) {
        var alle = (UserDefaults.standard.dictionary(forKey: "eigen.schalter") as? [String: Bool]) ?? [:]
        alle[schalter] = wert
        UserDefaults.standard.set(alle, forKey: "eigen.schalter")
    }

    /// Alle eigenen Werte löschen – danach gilt wieder die Steuerdatei
    nonisolated static func eigeneZuruecksetzen() {
        UserDefaults.standard.removeObject(forKey: "eigen.adressen")
        UserDefaults.standard.removeObject(forKey: "eigen.schalter")
    }

    nonisolated static func openLigaDBKuerzel(_ id: String) -> String? {
        datei?.openLigaDB?[id].flatMap { $0.isEmpty ? nil : $0 }
    }

    nonisolated static func fixtureDownloadKennung(_ id: String) -> String? {
        datei?.fixtureDownload?[id].flatMap { $0.isEmpty ? nil : $0 }
    }

    nonisolated static func wikipediaTitel(_ id: String) -> String? {
        datei?.wikipediaTitel?[id].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Zusätzliche Ligen aus der Steuerdatei (gemerkt, weil `LigaQuelle.alle` oft gefragt wird)
    nonisolated(unsafe) static var zusatzLigenCache: [Steuerdatei.ZusatzLiga] = gespeicherte()?.zusatzLigen ?? []

    /// Adresse mit eingesetzten Platzhaltern, z. B. `url(.fupaKalender, ["team": "…"])`
    nonisolated static func url(_ quelle: Datenquelle, _ werte: [String: String]) -> URL? {
        var text = adresse(quelle)
        for (schluessel, wert) in werte { text = text.replacingOccurrences(of: "{\(schluessel)}", with: wert) }
        return URL(string: text)
    }
}
