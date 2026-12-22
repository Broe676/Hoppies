import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// Hält das Vereinsverzeichnis im Speicher.
/// Beim Start werden die zuletzt aktualisierten Daten geladen – oder die mit der App gelieferten.
/// "@Observable" sorgt dafür, dass sich alle Ansichten nach einer Aktualisierung von selbst erneuern.
@Observable
final class VereinsDaten {
    static let shared = VereinsDaten()

    /// Alle Vereine aller Länder
    private(set) var vereine: [Verein] = []
    /// Saison der Ligazugehörigkeit, z. B. "2026/27"
    private(set) var saison: String = "2026/27"
    /// Wann die Daten zuletzt erfolgreich aus dem Internet aktualisiert wurden (nil = mitgelieferte Daten)
    private(set) var zuletztAktualisiert: Date?

    /// Länder mit Ligen – fertig sortiert für den Ligen-Tab
    private(set) var laender: [LigaLand] = []
    /// Vorschlagsliste aller Mannschaften – fertig sortiert für die Teamauswahl
    private(set) var mannschaftsVorschlaege: [Vorschlag] = []

    @ObservationIgnored private var nachName: [String: Verein] = [:]
    /// Vereine ohne selbst festgelegte Stadien (Grundlage für Aktualisierungen)
    @ObservationIgnored private var basis: [Verein] = []
    /// Selbst festgelegte Heimstadien (Schlüssel = Vereins-ID) – haben Vorrang vor allen anderen Daten
    private(set) var eigeneStadien: [String: VereinsStadion] = VereinsDaten.ladeEigeneStadien()

    private init() {
        einlesen()
    }

    /// Nach dem Import des GitHub-Datenpakets: Verzeichnis aus der neuen Datei lesen
    func neuEinlesen() {
        einlesen()
    }

    private func einlesen() {
        let mitgeliefert = Self.ladeMitgelieferte()
        if let gespeichert = Self.ladeGespeicherte() {
            // Liga aus der letzten Aktualisierung, Infos (Wappen, Stadion …) aus der App –
            // so kommen neue Wappen aus einem App-Update auch bei bereits aktualisierten Daten an
            let angereichert = Self.anreichern(gespeichert.vereine, mit: mitgeliefert)
            uebernehmen(angereichert, saison: gespeichert.saison, datum: gespeichert.datum)
        } else {
            uebernehmen(mitgeliefert, saison: "2026/27", datum: nil)
        }
    }

    /// Umbenannte Ligen (Dezember 2026): alte Namen in gespeicherten Daten auf die offiziellen Namen bringen
    static let umbenannteLigen: [String: String] = [
        "BE|Division 1A": "Jupiler Pro League",
        "BE|Division 1B": "Challenger Pro League",
        "ES|Primera División": "LaLiga",
        "ES|Segunda División": "LaLiga Hypermotion",
        "NL|Eerste Divisie": "Keuken Kampioen Divisie",
        "CL|Primera División": "Liga de Primera",
        "CL|Primera B": "Liga de Ascenso",
        "CO|Primera A": "Liga BetPlay",
        "CO|Primera B": "Torneo BetPlay",
        "PY|División de Honor": "Copa de Primera",
        "AR|Primera División": "Liga Profesional",
        "UY|Primera División": "Liga AUF Uruguaya",
        "IN|I-League": "Indian Football League",
        "LT|A Lyga": "Toplyga",
        "MD|Super Liga": "Liga",
        "HR|HNL": "SuperSport HNL",
        "ZA|Premiership": "Betway Premiership"
    ]

    /// Ergänzt gespeicherte Vereine um die Infos der mitgelieferten Daten (gleicher Schlüssel)
    private static func anreichern(_ vereine: [Verein], mit mitgeliefert: [Verein]) -> [Verein] {
        let nachSchluessel = Dictionary(mitgeliefert.compactMap { v in v.schluessel.map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        let nachName = Dictionary(mitgeliefert.map { ($0.land + "|" + $0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let angereichert = vereine.map { verein in
            // Erst der genaue Name (wichtig bei U23-Teams, die sich den Artikel mit den Profis teilen), dann der Schlüssel
            guard let info = nachName[verein.land + "|" + verein.name] ?? verein.schluessel.flatMap({ nachSchluessel[$0] }) else {
                guard let neu = umbenannteLigen[verein.land + "|" + verein.liga] else { return verein }
                return Verein(name: verein.name, liga: neu, stufe: verein.stufe, land: verein.land, stadt: verein.stadt,
                              bundesland: verein.bundesland, gruendung: verein.gruendung, stadion: verein.stadion,
                              wappen: verein.wappen, schluessel: verein.schluessel, aliase: verein.aliase,
                              farben: verein.farben, webseite: verein.webseite)
            }
            return Verein(name: verein.name, liga: umbenannteLigen[verein.land + "|" + verein.liga] ?? verein.liga,
                          stufe: verein.stufe, land: verein.land,
                          stadt: info.stadt ?? verein.stadt, bundesland: info.bundesland ?? verein.bundesland,
                          gruendung: info.gruendung ?? verein.gruendung, stadion: info.stadion ?? verein.stadion,
                          wappen: info.wappen ?? verein.wappen, schluessel: verein.schluessel,
                          aliase: info.aliase ?? verein.aliase,
                          farben: info.farben ?? verein.farben, webseite: info.webseite ?? verein.webseite)
        }

        // Vereine, die mit einem App-Update neu dazugekommen sind (z. B. neue Länder), sofort ergänzen
        let bekannteSchluessel = Set(vereine.compactMap(\.schluessel))
        let bekannteNamen = Set(vereine.map { $0.land + "|" + $0.name })
        let neu = mitgeliefert.filter { verein in
            !(verein.schluessel.map(bekannteSchluessel.contains) ?? false) && !bekannteNamen.contains(verein.land + "|" + verein.name)
        }
        return angereichert + neu
    }

    /// Findet einen Verein anhand seines Namens (Groß-/Kleinschreibung egal)
    func verein(_ name: String) -> Verein? {
        nachName[name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    /// Übernimmt neue Daten (z. B. nach einer Aktualisierung) und speichert sie dauerhaft
    func ersetzen(durch neue: [Verein], saison neueSaison: String) {
        uebernehmen(neue, saison: neueSaison, datum: .now)
        Self.speichern(Gespeichert(vereine: neue, saison: neueSaison, datum: .now))
    }

    /// Übernimmt gefundene Stadien (siehe `StadionErgaenzung`) und speichert dauerhaft
    func stadienErgaenzen(_ funde: [String: StadionErgaenzung.Fund]) {
        let neu = basis.map { verein -> Verein in
            guard let fund = funde[verein.id] else { return verein }
            return verein.mitStadion(fund.stadion, stadt: verein.stadt ?? fund.stadt)
        }
        uebernehmen(neu, saison: saison, datum: zuletztAktualisiert)
        Self.speichern(Gespeichert(vereine: neu, saison: saison, datum: zuletztAktualisiert ?? .now))
    }

    /// Vereine, deren Stadion-Position die App selbst gefunden hat (nicht aus den mitgelieferten Daten, nicht selbst festgelegt)
    var selbstGefundenePositionen: [Verein] {
        let mitgeliefert = Self.ladeMitgelieferte().filter { $0.stadion?.koordinate != nil }
        let namen = Set(mitgeliefert.map { $0.land + "|" + $0.name })
        let schluessel = Set(mitgeliefert.compactMap(\.schluessel))
        return basis.filter { verein in
            verein.stadion?.koordinate != nil && eigeneStadien[verein.id] == nil
                && !namen.contains(verein.land + "|" + verein.name)
                && !(verein.schluessel.map(schluessel.contains) ?? false)
        }
    }

    /// Verwirft unplausible Stadion-Positionen (Name bleibt), damit die Stadionsuche sie neu ermittelt
    func positionenVerwerfen(_ ids: Set<String>) {
        let neu = basis.map { verein -> Verein in
            guard ids.contains(verein.id), let stadion = verein.stadion else { return verein }
            return verein.mitStadion(VereinsStadion(name: stadion.name, kapazitaet: stadion.kapazitaet, breitengrad: nil, laengengrad: nil))
        }
        uebernehmen(neu, saison: saison, datum: zuletztAktualisiert)
        Self.speichern(Gespeichert(vereine: neu, saison: saison, datum: zuletztAktualisiert ?? .now))
    }

    /// Heimstadion selbst festlegen (`nil` = eigene Angabe entfernen, dann gilt wieder das Stadion aus dem Verzeichnis)
    func eigenesStadionSetzen(_ stadion: VereinsStadion?, fuer verein: Verein) {
        eigeneStadien[verein.id] = stadion
        Self.eigeneStadienSpeichern(eigeneStadien)
        uebernehmen(basis, saison: saison, datum: zuletztAktualisiert)
    }

    private func uebernehmen(_ ohneEigene: [Verein], saison neueSaison: String, datum: Date?) {
        basis = ohneEigene
        let neue = ohneEigene.map { verein in eigeneStadien[verein.id].map { verein.mitStadion($0) } ?? verein }
        vereine = neue
        saison = neueSaison
        zuletztAktualisiert = datum
        nachName = Dictionary(neue.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { erster, _ in erster })
        laender = Ligenverzeichnis.laender(aus: neue)
        mannschaftsVorschlaege = Vorschlaege.mannschaften(aus: neue)
    }

    // MARK: - Laden & Speichern

    /// Format der gespeicherten Datei
    private struct Gespeichert: Codable {
        let vereine: [Verein]
        let saison: String
        let datum: Date
    }

    /// Ablageort im App-Ordner "Application Support"
    private static var dateiURL: URL {
        URL.applicationSupportDirectory.appending(path: "Vereinsverzeichnis-aktuell.json")
    }

    private static var eigeneStadienURL: URL {
        URL.applicationSupportDirectory.appending(path: "Eigene-Heimstadien.json")
    }

    private static func ladeEigeneStadien() -> [String: VereinsStadion] {
        guard let daten = try? Data(contentsOf: eigeneStadienURL) else { return [:] }
        return (try? JSONDecoder().decode([String: VereinsStadion].self, from: daten)) ?? [:]
    }

    private static func eigeneStadienSpeichern(_ stadien: [String: VereinsStadion]) {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        if let daten = try? JSONEncoder().encode(stadien) { try? daten.write(to: eigeneStadienURL, options: .atomic) }
    }

    private static func ladeMitgelieferte() -> [Verein] {
        guard let url = Bundle.module.url(forResource: "Vereinsverzeichnis", withExtension: "json"),
              let daten = try? Data(contentsOf: url),
              let vereine = try? JSONDecoder().decode([Verein].self, from: daten) else { return [] }
        return vereine
    }

    private static func ladeGespeicherte() -> Gespeichert? {
        guard let daten = try? Data(contentsOf: dateiURL) else { return nil }
        return try? JSONDecoder().decode(Gespeichert.self, from: daten)
    }

    private static func speichern(_ inhalt: Gespeichert) {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        if let daten = try? JSONEncoder().encode(inhalt) {
            try? daten.write(to: dateiURL, options: .atomic)
        }
    }
}
