import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// GitHub-Import: Alle Daten (Spielpläne, Tabellen, Fakten, Vereinsverzeichnis, Spielorte) kommen als EINE ZIP-Datei
/// von der eigenen GitHub-Seite. Ist der Import an, fragt die App keine andere Quelle mehr ab.
///
/// Das Paket erzeugt die App selbst: Auf GitHub läuft jede Nacht der komplette Datenabgleich der App
/// (Test „Datenpaket erzeugen“ im Ziel GroundHoppiesTests) und legt die gespeicherten Dateien in die ZIP.
/// Ändert eine Quelle ihr Format, genügt es, den Code auf GitHub zu reparieren – die Apps müssen nicht aktualisiert werden.
///
/// Sicherheitsnetz: Ist das Paket länger als 3 Tage nicht zu bekommen, holt die App die Daten wieder direkt von den Quellen.
@Observable
final class Datenpaket {
    static let shared = Datenpaket()

    /// Eingebaute GitHub-Adresse – einmal eintragen, dann gilt sie für alle, die die App installieren.
    /// Beispiel: "https://BENUTZERNAME.github.io/Hoppies"
    nonisolated static let standardAdresse = "https://broe676.github.io/Hoppies"

    /// Pfade innerhalb der GitHub-Seite
    nonisolated static let paketPfad = "/daten/datenpaket.zip"
    nonisolated static let steuerdateiPfad = "/daten/steuerdatei.json"
    nonisolated static let infoPfad = "/daten/info.json"
    nonisolated static let berichtPfad = "/daten/bericht.json"

    /// Nach so vielen Tagen ohne erfolgreichen Import holt die App die Daten wieder selbst
    nonisolated static let tageBisErsatz: Double = 3

    /// Während das Paket auf GitHub erzeugt wird, muss die App die Quellen selbst abfragen.
    /// Erkennbar an der Umgebungsvariablen DATENPAKET_ZIEL (setzt der GitHub-Ablauf schon beim Start der App).
    nonisolated(unsafe) static var erzeugerModus = ProcessInfo.processInfo.environment["DATENPAKET_ZIEL"] != nil

    private(set) var laedt = false
    private(set) var fehler: String?
    /// Wann das geladene Paket auf GitHub erstellt wurde
    private(set) var paketErstellt: Date? = UserDefaults.standard.object(forKey: "paket.erstellt") as? Date
    private(set) var letzterImport: Date? = UserDefaults.standard.object(forKey: "paket.import") as? Date

    private init() {}

    // MARK: - Einstellungen

    /// Adresse der GitHub-Seite (ohne „/“ am Ende)
    nonisolated static var adresse: String {
        let eigene = UserDefaults.standard.string(forKey: "paket.adresse") ?? standardAdresse
        return eigene.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n"))
    }

    nonisolated static func adresseSetzen(_ wert: String) {
        let bereinigt = wert.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n"))
        UserDefaults.standard.set(bereinigt == standardAdresse ? nil : bereinigt, forKey: "paket.adresse")
    }

    /// Schalter „GitHub-Import“ – standardmäßig AN, sobald eine eingebaute Adresse eingetragen ist.
    /// Dann kommen alle Spielpläne aus dem Paket, das GitHub zweimal täglich erzeugt.
    nonisolated static var eingeschaltet: Bool {
        get { UserDefaults.standard.object(forKey: "paket.an") as? Bool ?? !standardAdresse.isEmpty }
        set { UserDefaults.standard.set(newValue, forKey: "paket.an") }
    }

    /// GitHub erzeugt das Paket zweimal täglich – nach so vielen Stunden lohnt ein Blick auf ein neueres
    nonisolated static let stundenBisNeuePruefung: Double = 4

    /// Seit dem letzten Import ist genug Zeit vergangen, dass es ein neueres Paket geben kann
    nonisolated static var pruefungFaellig: Bool {
        guard eingeschaltet, !adresse.isEmpty, !erzeugerModus else { return false }
        guard let zuletzt = UserDefaults.standard.object(forKey: "paket.geprueft") as? Date else { return true }
        return Date.now.timeIntervalSince(zuletzt) > stundenBisNeuePruefung * 3600
    }

    /// Ab so vielen Stunden ohne neues Paket erscheint ein Hinweis (GitHub-Lauf ausgefallen)
    nonisolated static let stundenBisVeraltet: Double = 36

    /// Kommt gerade alles aus dem Paket? (Schalter an, Adresse vorhanden, nicht ausgefallen, nicht beim Erzeugen)
    nonisolated static var aktiv: Bool {
        guard !erzeugerModus, eingeschaltet, !adresse.isEmpty else { return false }
        return !ausgefallen
    }

    /// Länger als 3 Tage kein erfolgreicher Import, obwohl es versucht wurde
    nonisolated static var ausgefallen: Bool {
        guard let seit = UserDefaults.standard.object(forKey: "paket.fehlerSeit") as? Date else { return false }
        return Date.now.timeIntervalSince(seit) > tageBisErsatz * 24 * 3600
    }

    // MARK: - Laden

    /// Lädt und übernimmt das Paket. Gibt `true` zurück, wenn es geklappt hat.
    @discardableResult
    func laden() async -> Bool {
        let basis = Self.adresse
        guard !Self.erzeugerModus, Self.eingeschaltet, !basis.isEmpty, !laedt,
              let url = URL(string: basis + Self.paketPfad), url.scheme == "https" else { return false }
        laedt = true
        defer { laedt = false }
        do {
            // Zuerst die winzige info.json: Gibt es überhaupt ein neueres Paket? Sonst bleibt alles, wie es ist.
            if let erstellt = await Self.erstelltAufGitHub(basis), let bekannt = paketErstellt, erstellt <= bekannt {
                UserDefaults.standard.set(Date.now, forKey: "paket.geprueft")
                UserDefaults.standard.removeObject(forKey: "paket.fehlerSeit")
                Systemmeldungen.shared.erledigt("datenpaket")
                altersHinweisPruefen()
                return true
            }
            var anfrage = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
            anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
            let (daten, antwort) = try await URLSession.shared.data(for: anfrage)
            guard (antwort as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            // Entpacken und Dateien schreiben im Hintergrund
            let erstellt = try await Hintergrund.ausfuehren { () -> Result<Date, Error> in
                Result { try Self.uebernehmen(daten) }
            }.get()
            Self.neuEinlesen()
            paketErstellt = erstellt
            letzterImport = .now
            fehler = nil
            UserDefaults.standard.set(erstellt, forKey: "paket.erstellt")
            UserDefaults.standard.set(Date.now, forKey: "paket.import")
            UserDefaults.standard.set(Date.now, forKey: "paket.geprueft")
            UserDefaults.standard.removeObject(forKey: "paket.fehlerSeit")
            Systemmeldungen.shared.erledigt("datenpaket")
            // Alte Hinweise der einzelnen Quellen sind jetzt bedeutungslos
            Systemmeldungen.shared.quellenMeldungenEntfernen()
            // Prüfbericht: Probleme einzelner Spielpläne als Hinweis (rote Zahl am Tab „Einstellungen“)
            Self.bericht?.hinweiseAktualisieren()
            altersHinweisPruefen()
            return true
        } catch {
            fehler = error.localizedDescription
            if UserDefaults.standard.object(forKey: "paket.fehlerSeit") == nil {
                UserDefaults.standard.set(Date.now, forKey: "paket.fehlerSeit")
            }
            Systemmeldungen.shared.melden(
                "datenpaket", bereich: "GitHub",
                text: Self.ausgefallen
                    ? String(localized: "Das Datenpaket von GitHub ist seit mehreren Tagen nicht erreichbar – die App holt die Daten bis dahin wieder direkt von den Quellen. (\(error.localizedDescription))")
                    : String(localized: "Das Datenpaket von GitHub konnte nicht geladen werden – es gelten die zuletzt geladenen Daten. (\(error.localizedDescription))"))
            return false
        }
    }

    // MARK: - Inhalt des Pakets

    /// Ordner (im Zwischenspeicher) und einzelne Dateien (im App-Ordner), die das Paket enthält
    nonisolated static let ordner = ["Spielplan", "Tabellen", "Fakten"]
    nonisolated static let einzelDateien = ["Vereinsverzeichnis-aktuell.json", "Spielorte.json"]

    nonisolated private struct Info: Codable {
        let version: Int
        let erstellt: Date
    }

    nonisolated enum Fehler: LocalizedError {
        case ungueltig
        var errorDescription: String? { String(localized: "Das Datenpaket ist unvollständig oder beschädigt.") }
    }

    /// Schreibt die Dateien aus der ZIP an ihren Platz – nur bekannte Ordner und Dateinamen, nichts anderes.
    /// Gibt den Erstellungszeitpunkt des Pakets zurück.
    nonisolated static func uebernehmen(_ zip: Data, zwischenspeicher: URL = .cachesDirectory,
                                        appOrdner: URL = .applicationSupportDirectory) throws -> Date {
        let eintraege = try ZipLeser.eintraege(aus: zip)
        guard let infoDaten = eintraege.first(where: { $0.name == "info.json" })?.daten else { throw Fehler.ungueltig }
        let dekodierer = JSONDecoder()
        dekodierer.dateDecodingStrategy = .iso8601
        let info = try dekodierer.decode(Info.self, from: infoDaten)
        // Ein Paket ohne Spielpläne ist sicher kaputt – dann lieber die alten Daten behalten
        guard eintraege.contains(where: { $0.name.hasPrefix("Spielplan/") }) else { throw Fehler.ungueltig }

        let fm = FileManager.default
        for name in ordner where eintraege.contains(where: { $0.name.hasPrefix(name + "/") }) {
            let ziel = zwischenspeicher.appending(path: name, directoryHint: .isDirectory)
            try? fm.removeItem(at: ziel)
            try fm.createDirectory(at: ziel, withIntermediateDirectories: true)
            for eintrag in eintraege where eintrag.name.hasPrefix(name + "/") {
                let datei = (eintrag.name as NSString).lastPathComponent
                guard datei.hasSuffix(".json"), !datei.hasPrefix(".") else { continue }
                try eintrag.daten.write(to: ziel.appending(path: datei), options: .atomic)
            }
        }
        try fm.createDirectory(at: appOrdner, withIntermediateDirectories: true)
        for datei in einzelDateien {
            if let eintrag = eintraege.first(where: { $0.name == datei }) {
                try eintrag.daten.write(to: appOrdner.appending(path: datei), options: .atomic)
            }
        }
        // Prüfbericht (fehlt in älteren Paketen)
        if let eintrag = eintraege.first(where: { $0.name == Pruefbericht.dateiname }),
           (try? Pruefbericht.dekodierer.decode(Pruefbericht.self, from: eintrag.daten)) != nil {
            try eintrag.daten.write(to: berichtURL(appOrdner), options: .atomic)
        }
        return info.erstellt
    }

    /// Erstellungszeit des Pakets laut info.json auf GitHub (wenige Bytes – ohne die ZIP zu laden)
    private static func erstelltAufGitHub(_ basis: String) async -> Date? {
        guard let url = URL(string: basis + infoPfad) else { return nil }
        var anfrage = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let dekodierer = JSONDecoder()
        dekodierer.dateDecodingStrategy = .iso8601
        return (try? dekodierer.decode(Info.self, from: daten))?.erstellt
    }

    /// Hinweis, wenn GitHub länger kein neues Paket erzeugt hat (z. B. Ablauf abgeschaltet oder Quelle defekt)
    private func altersHinweisPruefen() {
        let kennung = "datenpaket|alt"
        guard let erstellt = paketErstellt, Date.now.timeIntervalSince(erstellt) > Self.stundenBisVeraltet * 3600 else {
            Systemmeldungen.shared.erledigt(kennung)
            return
        }
        let datum = erstellt.formatted(date: .abbreviated, time: .shortened)
        Systemmeldungen.shared.melden(kennung, bereich: "GitHub",
            text: String(localized: "Das Datenpaket auf GitHub ist vom \(datum) – seitdem wurde kein neues erzeugt. Bitte den Ablauf auf GitHub prüfen (Reiter „Actions“)."))
    }

    /// Der Prüfbericht des zuletzt geladenen Pakets
    nonisolated static var bericht: Pruefbericht? {
        guard let daten = try? Data(contentsOf: berichtURL()) else { return nil }
        return try? Pruefbericht.dekodierer.decode(Pruefbericht.self, from: daten)
    }

    nonisolated private static func berichtURL(_ appOrdner: URL = .applicationSupportDirectory) -> URL {
        appOrdner.appending(path: "Pruefbericht.json")
    }

    /// Nach dem Import: alle Dienste lesen ihre Dateien neu ein
    private static func neuEinlesen() {
        VereinsDaten.shared.neuEinlesen()
        Spielort.neuEinlesen()
        SpielplanDienst.shared.ausDateienNeuLaden()
        TabellenDienst.shared.speicherLeeren()
        FaktenDienst.shared.speicherLeeren()
    }

    // MARK: - Erzeugen (läuft auf GitHub)

    /// Legt alle gespeicherten Daten als Ordner ab – GitHub packt ihn danach als ZIP.
    nonisolated static func ablegen(in ziel: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: ziel)
        try fm.createDirectory(at: ziel, withIntermediateDirectories: true)
        for name in ordner {
            let quelle = URL.cachesDirectory.appending(path: name, directoryHint: .isDirectory)
            if fm.fileExists(atPath: quelle.path(percentEncoded: false)) {
                try fm.copyItem(at: quelle, to: ziel.appending(path: name, directoryHint: .isDirectory))
            }
        }
        for datei in einzelDateien {
            let quelle = URL.applicationSupportDirectory.appending(path: datei)
            if fm.fileExists(atPath: quelle.path(percentEncoded: false)) { try fm.copyItem(at: quelle, to: ziel.appending(path: datei)) }
        }
        let kodierer = JSONEncoder()
        kodierer.dateEncodingStrategy = .iso8601
        try kodierer.encode(Info(version: 1, erstellt: .now)).write(to: ziel.appending(path: "info.json"))
    }
}
