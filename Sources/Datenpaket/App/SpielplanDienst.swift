import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// Holt Spielpläne und Ergebnisse:
/// - OpenLigaDB (kostenlos, ohne Anmeldung): Bundesliga, 2. Bundesliga, 3. Liga sowie – von der Community
///   gepflegt – Regionalliga Nord und Nordost, Oberliga Niederrhein, NOFV-Oberliga Süd
/// - openfootball (kostenlos, ohne Schlüssel, GitHub): Termine vieler 1. und 2. Ligen – die App prüft je Liga selbst,
///   ob es eine Datei gibt; neue Ligen dort werden so automatisch übernommen
/// - fixturedownload.com (privat und nicht kommerziell): League One/Two, Scottish Premiership, Süper Lig, MLS, A-League
/// - FuPa.net (Kalender je Mannschaft) für deutsche Regional- und Oberligen ohne andere Quelle (siehe FuPa)
/// - Eigene CSV-Datei pro Liga (siehe SpielplanCSV) – nur, wenn kein Dienst einen Spielplan liefert (der Dienst hat Vorrang)
@Observable
final class SpielplanDienst {
    static let shared = SpielplanDienst()

    /// Geladene Spiele je Liga (Schlüssel = Liga-ID, z. B. "DE|Bundesliga") – ohne selbst gesetzte Termine
    private var geladen: [String: [Spiel]] = [:]
    /// Selbst gesetzte Termine (Schlüssel siehe `terminSchluessel`) – haben Vorrang vor allen Quellen
    private(set) var eigeneTermine: [String: Date] = SpielplanDienst.termineLaden()
    /// Wann die Spiele einer Liga zuletzt geladen wurden
    private(set) var stand: [String: Date] = [:]
    private(set) var laedt: Set<String> = []
    private(set) var fehler: [String: String] = [:]
    /// Selbst importierte Spielpläne (Schlüssel = Liga-ID)
    private var eigene: [String: [Spiel]] = [:]
    /// Termine aus openfootball, wenn ein anderer Dienst die Hauptquelle ist (ergänzt fehlende Termine)
    private(set) var zweitquelle: [String: [Spiel]] = [:]
    /// openfootball-Dateien, die es (noch) nicht gibt – mit Zeitpunkt der Prüfung (wird nach einer Woche erneut versucht)
    @ObservationIgnored var openfootballFehlt: [String: Date] = (UserDefaults.standard.dictionary(forKey: "openfootballFehlt") as? [String: Date]) ?? [:]
    /// Bei OpenLigaDB selbst gefundene Ligen (Liga-ID → Kürzel), z. B. neue Community-Ligen
    @ObservationIgnored var entdeckt: [String: String] = (UserDefaults.standard.dictionary(forKey: "openLigaDBEntdeckt") as? [String: String]) ?? [:]
    /// Ergebnisse aus der Wikipedia-Kreuztabelle (ohne Datum), Schlüssel = Liga-ID
    private(set) var paarungen: [String: [Paarung]] = [:]
    /// Gewinner-Quelle je Liga aus den gespeicherten Spielplänen (für die Anzeige)
    @ObservationIgnored private var quellenCache: [String: String?] = [:]

    /// Nach einer Stunde wird beim Öffnen neu geladen
    private static let haltbarkeit: TimeInterval = 60 * 60

    /// Welche Liga über welchen Dienst kommt
    enum Quelle {
        case openLigaDB(String)
        /// openfootball, Pfad wie „2026-27/de.1“
        case openfootball(String)
        /// FuPa.net (Kalender je Mannschaft), Kennung der Liga wie „oberliga-niedersachsen“
        case fupa(String)
        /// Nationaler Pokal aus der englischen Wikipedia (Titelmuster der Saisonseite)
        case wikipediaPokal(String)
        /// fixturedownload.com (kompletter Spielplan als JSON), Kennung wie „efl-league-one-2026“
        case fixtureDownload(String)
        /// Nur Ergebnisse und Spiele der nächsten Tage (football-data.co.uk) – für Ligen ohne andere Quelle
        case footballDataCoUk
        /// Öffentlicher Kalender der Liga bzw. ihrer Mannschaften (fixtur.es, fotball.no – siehe `kalenderLigen`)
        case kalender
        /// Selbst per CSV importiert
        case eigeneDatei
        /// WM/EM: OpenLigaDB und Wikipedia, kommende oder letzte Ausgabe (siehe `Turnier`)
        case turnier

        /// Name für den Quellen-Wächter
        var waechterName: String {
            switch self {
            case .openLigaDB: "openLigaDB"
            case .openfootball: "openfootball"
            case .fupa: "fupa"
            case .wikipediaPokal: "wikipediaPokal"
            case .fixtureDownload: "fixtureDownload"
            case .footballDataCoUk: "footballDataCoUk"
            case .kalender: "kalender"
            case .eigeneDatei: "eigeneDatei"
            case .turnier: "wikipediaPokal"
            }
        }
    }

    /// Ligen ohne andere Quelle, deren kompletter Spielplan bei fixturedownload.com steht.
    /// Nutzung mit Erlaubnis des Betreibers (Dezember 2026).
    static let fixtureDownloadLigen: [String: String] = [
        "GB-ENG|League One": "efl-league-one",
        "GB-ENG|League Two": "efl-league-two",
        "GB-SCT|Premiership": "scottish-premiership",
        "TR|Süper Lig": "super-lig",
        "US|Major League Soccer": "mls",
        "AU|A-League Men": "aleague-men",
        // Frauen: englische Women's Super League (Tabelle weiter von Wikipedia)
        "W|Women's Super League": "wsl"
    ]

    /// fixturedownload als Ersatz, wenn die Hauptquelle (OpenLigaDB, openfootball …) einmal nichts liefert
    static let fixtureDownloadErsatz: [String: String] = [
        "DE|Bundesliga": "bundesliga", "GB-ENG|Premier League": "epl", "ES|LaLiga": "la-liga", "IT|Serie A": "serie-a",
        "FR|Ligue 1": "ligue-1", "NL|Eredivisie": "eredivisie", "FR|Ligue 2": "ligue-2", "PT|Primeira Liga": "primeira-liga",
        "EU|Champions League": "champions-league", "EU|Europa League": "europa-league", "EU|Conference League": "conference-league"
    ]

    /// Über welchen Dienst kommt diese Liga gerade?
    /// Ein Dienst (API) hat Vorrang – die eigene CSV-Datei springt nur ein, wenn es keinen gibt (oder er nichts liefert)
    func quelle(fuer ligaID: String) -> Quelle? {
        if Turnier.fuer(ligaID) != nil { return .turnier }
        if let dienst = Self.quellen[ligaID] { return dienst }
        if let pokal = Pokal.mitID(ligaID) {
            if let kuerzel = entdeckt[ligaID] ?? pokal.aktuellesKuerzel { return .openLigaDB(kuerzel) }
            if let muster = pokal.wikiMuster {
                return .wikipediaPokal(muster)
            }
        }
        if let kuerzel = entdeckt[ligaID] { return .openLigaDB(kuerzel) }
        // fixturedownload vor openfootball: openfootball wird seit Herbst 2026 kaum noch gepflegt
        if let kennung = fixtureDownloadKennung(ligaID) { return .fixtureDownload(kennung) }
        if let pfad = openfootballVerfuegbar(ligaID) { return .openfootball(pfad) }
        if Self.kalenderLigen[ligaID] != nil { return .kalender }
        // Nur Ergebnisse (und die nächsten Tage) von football-data.co.uk – besser als gar kein Spielplan
        if Self.footballDataCoUkLigen[ligaID] != nil { return .footballDataCoUk }
        if FuPa.unterstuetzt(ligaID), !fupaZuletztFehlgeschlagen(ligaID) {
            return .fupa(FuPa.kennung(fuer: ligaID))
        }
        return eigene[ligaID] != nil ? .eigeneDatei : nil
    }

    // MARK: - FuPa

    /// Ligen, die bei FuPa zuletzt nicht geklappt haben – nach einem Tag wird es erneut versucht
    @ObservationIgnored private var fupaFehlt: [String: Date] = (UserDefaults.standard.dictionary(forKey: "fupaFehlt") as? [String: Date]) ?? [:]

    /// Hat FuPa für diese Liga zuletzt nicht geklappt? (dann einen Tag lang nicht erneut versuchen)
    private func fupaZuletztFehlgeschlagen(_ ligaID: String) -> Bool {
        guard let datum = fupaFehlt[ligaID] else { return false }
        return Date.now.timeIntervalSince(datum) < 24 * 60 * 60
    }

    /// Ergebnis eines FuPa-Abrufs merken und als Hinweis unter Einstellungen → Systeminformationen zeigen
    private func fupaErgebnis(_ ligaID: String, fehler: String?) {
        let kennung = "fupa|" + ligaID
        let ligaName = ligaID.components(separatedBy: "|").last ?? ligaID
        if let fehler {
            fupaFehlt[ligaID] = .now
            Systemmeldungen.shared.melden(kennung, bereich: "FuPa", text: String(localized: "\(ligaName): \(fehler) Die App versucht es morgen erneut; bis dahin gelten CSV-Datei und Kreuztabelle."))
        } else {
            fupaFehlt[ligaID] = nil
            Systemmeldungen.shared.erledigt(kennung)
        }
        UserDefaults.standard.set(fupaFehlt, forKey: "fupaFehlt")
    }

    static let quellen: [String: Quelle] = [
        "DE|Bundesliga": .openLigaDB("bl1"),
        "DE|2. Bundesliga": .openLigaDB("bl2"),
        "DE|3. Liga": .openLigaDB("bl3"),
        // Von der OpenLigaDB-Community gepflegt – nicht immer vollständig
        "DE|Regionalliga Nord": .openLigaDB("rln"),
        "DE|Regionalliga Nordost": .openLigaDB("rlno"),
        "DE|Oberliga Niederrhein": .openLigaDB("OL1"),
        "DE|NOFV-Oberliga Süd": .openLigaDB("nofvos")
    ]

    private init() {
        eigene = Self.eigeneLaden()
        abbruchHinweiseEntfernen()
    }

    /// Früher wurden abgebrochene Abrufe fälschlich als FuPa-Fehler gemeldet und 24 Stunden gesperrt – aufräumen
    private func abbruchHinweiseEntfernen() {
        for meldung in Systemmeldungen.shared.meldungen where meldung.id.hasPrefix("fupa|") {
            let text = meldung.text.lowercased()
            guard text.contains("abgebrochen") || text.contains("cancelled") else { continue }
            Systemmeldungen.shared.erledigt(meldung.id)
            fupaFehlt[String(meldung.id.dropFirst("fupa|".count))] = nil
        }
        UserDefaults.standard.set(fupaFehlt, forKey: "fupaFehlt")
    }

    /// Gibt es für diese Liga Spielplandaten (ggf. mit Schlüssel)?
    func unterstuetzt(_ ligaID: String) -> Bool {
        switch quelle(fuer: ligaID) {
        case .openLigaDB, .eigeneDatei, .openfootball, .fupa, .wikipediaPokal, .fixtureDownload, .footballDataCoUk, .kalender, .turnier: true
        case nil: false
        }
    }

    // MARK: - Laden

    /// `nurOhneDaten`: beim Öffnen einer Seite – nur laden, wenn noch nichts gespeichert ist
    /// (aktualisiert wird im nächtlichen Datenabgleich)
    func laden(_ ligaID: String, erzwingen: Bool = false, nurOhneDaten: Bool = false) async {
        if geladen[ligaID] == nil, let gespeichert = Self.ausDatei(ligaID) {
            geladen[ligaID] = gespeichert.spiele
            stand[ligaID] = gespeichert.stand
        }
        if nurOhneDaten, geladen[ligaID] != nil { return }
        guard let quelle = quelle(fuer: ligaID) else { return }
        // Eigener Spielplan: kommt aus der Datei, nicht aus dem Internet
        if case .eigeneDatei = quelle {
            geladen[ligaID] = eigene[ligaID].map { ergebnisseZuordnen($0, ligaID: ligaID).spiele }
            stand[ligaID] = Self.eigeneStand(ligaID)
            fehler[ligaID] = nil
            return
        }
        // GitHub-Import aktiv: alles kommt aus dem Datenpaket, keine andere Quelle abfragen
        if Datenpaket.aktiv { return }
        // openfootball ändert sich selten: 12 Stunden statt einer Stunde aufheben
        let haltbarkeit: TimeInterval
        // openfootball ändert sich selten: 12 Stunden. FuPa (viele Abrufe je Liga): einmal am Tag. Sonst eine Stunde
        switch quelle {
        case .openfootball, .fixtureDownload, .footballDataCoUk, .kalender: haltbarkeit = 12 * 60 * 60
        case .fupa, .wikipediaPokal: haltbarkeit = 24 * 60 * 60
        case .turnier: haltbarkeit = 6 * 60 * 60
        default: haltbarkeit = Self.haltbarkeit
        }
        if !erzwingen, let zuletzt = stand[ligaID], Date.now.timeIntervalSince(zuletzt) < haltbarkeit { return }
        guard unterstuetzt(ligaID), !laedt.contains(ligaID) else { return }
        laedt.insert(ligaID)
        defer { laedt.remove(ligaID) }

        let kandidaten = Self.kandidaten(fuer: ligaID)
        let ligaName = ligaID.components(separatedBy: "|").last ?? ligaID
        let vorher = geladen[ligaID]?.count ?? 0

        // 1. Hauptquelle
        var neu: [Spiel] = []
        var hauptFehler: Error?
        do {
            switch quelle {
            case .openLigaDB(let kuerzel):
                neu = try await Self.ladeOpenLigaDB(kuerzel, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)
            case .eigeneDatei:
                return
            case .openfootball(let pfad):
                neu = await ladeOpenfootball(pfad, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)
            case .fixtureDownload(let kennung):
                neu = Self.fixtureDownloadMitRunden(ligaID, await Self.ladeFixtureDownload(kennung, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten))
            case .footballDataCoUk:
                neu = await Self.ladeFootballDataCoUk(ligaID, ligaName: ligaName, kandidaten: kandidaten)
            case .kalender:
                neu = await Self.ladeKalender(ligaID, ligaName: ligaName, kandidaten: kandidaten)
            case .turnier:
                guard let pokal = Pokal.mitID(ligaID), let turnier = Turnier.fuer(ligaID) else { return }
                neu = await turnier.spiele(pokal: pokal)
            case .wikipediaPokal(let muster):
                guard let pokal = Pokal.mitID(ligaID) else { return }
                neu = await WikipediaPokal.spiele(pokal: pokal, muster: muster)
            case .fupa:
                // Eigener Task: Verlässt man die Seite, läuft der Abruf trotzdem zu Ende (statt abgebrochen zu werden)
                let abruf = Task { try await FuPa.spieleUndPokale(ligaID: ligaID, kandidaten: kandidaten) }
                do {
                    let ergebnis = try await abruf.value
                    neu = ergebnis.spiele
                    // Beifang: Landespokalspiele aus denselben Kalendern
                    landespokaleUebernehmen(ergebnis.pokale)
                    fupaErgebnis(ligaID, fehler: neu.isEmpty ? String(localized: "Es wurden keine Ligaspiele gefunden.") : nil)
                } catch where Self.istAbbruch(error) {
                    // Abgebrochen ist kein Fehler von FuPa – kein Hinweis, keine Sperre
                    return
                } catch {
                    fupaErgebnis(ligaID, fehler: error.localizedDescription)
                }
            }
        } catch {
            if Self.istAbbruch(error) { return }
            hauptFehler = error
        }
        Quellenwaechter.ergebnis(quelle.waechterName, erfolg: !neu.isEmpty)

        // 2. Weitere Quellen derselben Liga – die Frischeprüfung wählt die aktuellste und ergänzt aus den anderen
        var nurErgebnisse = false
        if case .footballDataCoUk = quelle { nurErgebnisse = true }
        var listen = [Frischepruefung.Liste(quelle: quelle.waechterName, spiele: neu, nurErgebnisse: nurErgebnisse)]
        listen += await weitereQuellen(ligaID, hauptquelle: quelle, ligaName: ligaName, kandidaten: kandidaten)
        let pruefung = Frischepruefung.zusammenfuehren(listen)
        var spiele = pruefung?.spiele ?? []

        // Frauenwettbewerbe: Teams ohne Frauen-Zusatz („Chelsea“) bekommen „Women“ – sonst würden sie
        // mit den Männervereinen gleichen Namens verbunden (Stadion, Vereinsseite)
        if ligaID.hasPrefix("W|") {
            let zusatz = #"(?i)(women|frauen|femminile|féminine|ladies|\bw\.?f\.?c\.?)"#
            func mitZusatz(_ name: String) -> String { name.range(of: zusatz, options: .regularExpression) == nil ? name + " Women" : name }
            spiele = spiele.map { Turnier.mitNamen($0, heim: mitZusatz($0.heim), gast: mitZusatz($0.gast)) }
        }
        // Europapokale: falsche Ergebnisse von OpenLigaDB mit Wikipedia berichtigen
        if !spiele.isEmpty, let seite = LigaphaseKorrektur.seite(fuer: ligaID),
           let text = await LigenAktualisierung.ladeSeite(wiki: "en", titel: WikipediaPokal.titel(seite)) {
            let richtig = await LigaphaseKorrektur.ergebnisse(text, kandidaten: Vereinsverzeichnis.alle)
            spiele = LigaphaseKorrektur.anwenden(spiele, ergebnisse: richtig)
        }

        // 3. Für den Prüfbericht (nur im GitHub-Generator)
        PruefberichtSammler.shared.merken(Pruefbericht.eintrag(id: ligaID, ergebnis: pruefung.map {
            Frischepruefung.Ergebnis(spiele: spiele, quelle: $0.quelle, ergaenzt: $0.ergaenzt,
                                     abweichendeTermine: $0.abweichendeTermine, ohneErgebnis: $0.ohneErgebnis)
        }, vorherigeSpiele: vorher))

        // 4. Übernehmen – ohne neue Daten bleiben die gespeicherten Spiele stehen
        if !spiele.isEmpty {
            geladen[ligaID] = spiele
            quellenCache[ligaID] = .some(pruefung?.quelle)
            Self.inDatei(Gespeichert(spiele: spiele, stand: .now, quelle: pruefung?.quelle), ligaID)
            fehler[ligaID] = nil
        } else if let eigen = eigene[ligaID] {
            // Die eigene CSV-Datei springt ein
            geladen[ligaID] = ergebnisseZuordnen(eigen, ligaID: ligaID).spiele
            fehler[ligaID] = nil
        } else if let hauptFehler {
            fehler[ligaID] = hauptFehler.localizedDescription
        }
        stand[ligaID] = .now
    }

    /// Weitere Quellen einer Liga für die Frischeprüfung.
    /// In der App nur günstige Abrufe (je eine Datei); im GitHub-Generator zusätzlich FuPa und football-data.org.
    private func weitereQuellen(_ ligaID: String, hauptquelle: Quelle, ligaName: String, kandidaten: [Verein]) async -> [Frischepruefung.Liste] {
        var listen: [Frischepruefung.Liste] = []
        // openfootball (meist veraltet, aber manchmal mit Spielen, die anderswo fehlen)
        if let pfad = openfootballVerfuegbar(ligaID) {
            if case .openfootball = hauptquelle {} else {
                let spiele = await ladeOpenfootball(pfad, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)
                zweitquelle[ligaID] = spiele.isEmpty ? nil : spiele
                listen.append(.init(quelle: "openfootball", spiele: spiele))
            }
        }
        // fixturedownload
        if let kennung = fixtureDownloadKennung(ligaID) {
            if case .fixtureDownload = hauptquelle {} else {
                let spiele = await Self.ladeFixtureDownload(kennung, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)
                listen.append(.init(quelle: "fixtureDownload", spiele: Self.fixtureDownloadMitRunden(ligaID, spiele)))
            }
        }
        // OpenLigaDB-Community-Ligen (z. B. Premier League, Eredivisie)
        if let kuerzel = Self.openLigaDBZweitquellen[ligaID] {
            if case .openLigaDB = hauptquelle {} else {
                let spiele = (try? await Self.ladeOpenLigaDB(kuerzel, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)) ?? []
                listen.append(.init(quelle: "openLigaDBCommunity", spiele: spiele))
            }
        }
        // football-data.co.uk: Ergebnisse als Gegenprobe
        if Self.footballDataCoUkLigen[ligaID] != nil {
            if case .footballDataCoUk = hauptquelle {} else {
                let spiele = await Self.ladeFootballDataCoUk(ligaID, ligaName: ligaName, kandidaten: kandidaten)
                listen.append(.init(quelle: "footballDataCoUk", spiele: spiele, nurErgebnisse: true))
            }
        }
        guard Datenpaket.erzeugerModus else { return listen }
        // Nur auf GitHub: öffentliche Kalender (fixtur.es) als Gegenprobe …
        if Self.kalenderLigen[ligaID] != nil {
            if case .kalender = hauptquelle {} else {
                let spiele = await Self.ladeKalender(ligaID, ligaName: ligaName, kandidaten: kandidaten)
                listen.append(.init(quelle: "kalender", spiele: spiele))
            }
        }
        // … football-data.org (Schlüssel) …
        if Self.footballDataOrgLigen[ligaID] != nil {
            let spiele = await Self.ladeFootballDataOrg(ligaID, ligaName: ligaName, kandidaten: kandidaten)
            listen.append(.init(quelle: "footballDataOrg", spiele: spiele))
        }
        // … und FuPa als zweite Quelle für deutsche Ligen, deren Hauptquelle die (ehrenamtlich gepflegte) OpenLigaDB ist
        if case .openLigaDB = hauptquelle, ligaID.hasPrefix("DE|"), FuPa.unterstuetzt(ligaID),
           let ligen = Ligenverzeichnis.laender.first(where: { $0.code == "DE" })?.ligen,
           let liga = ligen.first(where: { $0.id == ligaID }), liga.stufe >= 4 {
            if let ergebnis = try? await FuPa.spieleUndPokale(ligaID: ligaID, kandidaten: kandidaten) {
                landespokaleUebernehmen(ergebnis.pokale)
                listen.append(.init(quelle: "fupa", spiele: ergebnis.spiele))
            }
        }
        return listen
    }

    /// Europapokale bei fixturedownload: Runden 1–8 sind die Ligaphase („1. Spieltag“) – sonst fehlt die Tabelle
    static func fixtureDownloadMitRunden(_ ligaID: String, _ spiele: [Spiel]) -> [Spiel] {
        guard ligaID.hasPrefix("EU|") else { return spiele }
        return spiele.map { s in
            guard s.runde == nil, let tag = s.spieltag, tag <= 8 else { return s }
            return Turnier.mitRunde(s, String(localized: "\(tag). Spieltag"))
        }
    }

    /// Kennung bei fixturedownload (mit Saisonjahr), falls die Liga dort steht
    func fixtureDownloadKennung(_ ligaID: String) -> String? {
        guard let kennung = Self.fixtureDownloadLigen[ligaID] ?? Self.fixtureDownloadErsatz[ligaID] else { return nil }
        // Saisonjahr: Beginn der Saison bzw. das Kalenderjahr (MLS)
        let kalenderjahr = Ligenverzeichnis.laender.flatMap(\.ligen).first { $0.id == ligaID }
            .flatMap { TabellenDienst.quelle(fuer: $0)?.0.kalenderjahr } ?? false
        let jahr = kalenderjahr ? Saison.aktuellesKalenderjahr : Saison.aktuell.startJahr
        return "\(kennung)-\(jahr)"
    }

    /// Von der OpenLigaDB-Community gepflegte Spielpläne, die als zweite Quelle dienen
    static let openLigaDBZweitquellen: [String: String] = ["GB-ENG|Premier League": "pl", "NL|Eredivisie": "ere"]

    // MARK: - Mehrere Ligen (für „Spiele in der Nähe“)

    /// Alle Ligen mit Terminen: OpenLigaDB (fest hinterlegt und selbst entdeckt), openfootball, FuPa,
    /// eigene CSV-Spielpläne und Ligen mit selbst gesetzten Terminen
    var verfuegbareLigen: [String] {
        let dienste = Set(Self.quellen.keys).union(entdeckt.keys).union(Pokal.alleMitLandespokalen.map(\.id))
        // Ligen mit freier Quelle: openfootball, fixturedownload, football-data.co.uk oder öffentlicher Kalender
        let offen = Ligenverzeichnis.laender.flatMap(\.ligen).map(\.id).filter {
            openfootballVerfuegbar($0) != nil || fixtureDownloadKennung($0) != nil
                || Self.footballDataCoUkLigen[$0] != nil || Self.kalenderLigen[$0] != nil
        }
        let mitTermin = eigeneTermine.keys.compactMap { $0.components(separatedBy: "#").first }
        let fupa = Ligenverzeichnis.laender.flatMap(\.ligen).map(\.id).filter { FuPa.unterstuetzt($0) }
        return Array(dienste.union(eigene.keys).union(offen).union(mitTermin).union(fupa)).sorted()
    }

    // MARK: - Abgleich im Hintergrund

    /// Nach dem Import des GitHub-Datenpakets: alles aus den neuen Dateien lesen
    func ausDateienNeuLaden() {
        geladen.removeAll()
        stand.removeAll()
        zweitquelle.removeAll()
        fehler.removeAll()
        quellenCache.removeAll()
        gespeicherteLaden()
    }

    /// Gespeicherte Spielpläne aller Ligen von der Festplatte holen – ohne Internet, in Sekundenbruchteilen
    func gespeicherteLaden() {
        for id in verfuegbareLigen where geladen[id] == nil {
            if let gespeichert = Self.ausDatei(id) {
                geladen[id] = gespeichert.spiele
                stand[id] = gespeichert.stand
            } else if case .eigeneDatei = quelle(fuer: id), let eigen = eigene[id] {
                geladen[id] = ergebnisseZuordnen(eigen, ligaID: id).spiele
            }
        }
    }

    // MARK: - Landespokale

    /// Pokalspiele der Vereine einer Regional-/Oberliga, deren Termine NICHT von FuPa kommen (z. B. Regionalliga Nord
    /// über OpenLigaDB): FuPa-Kalender der Vereine nur für die Pokalspiele laden – höchstens einmal am Tag.
    func landespokaleNachladen(_ ligaID: String) async {
        guard !Datenpaket.aktiv else { return }   // kommt mit dem GitHub-Datenpaket
        if case .fupa = quelle(fuer: ligaID) { return }   // kommt dort ohnehin mit
        let schluessel = "pokaleGeladen-" + ligaID
        if let zuletzt = UserDefaults.standard.object(forKey: schluessel) as? Date, Date.now.timeIntervalSince(zuletzt) < 20 * 3600 { return }
        let kandidaten = Self.kandidaten(fuer: ligaID)
        let abruf = Task { try await FuPa.spieleUndPokale(ligaID: ligaID, kandidaten: kandidaten) }
        guard let ergebnis = try? await abruf.value else { return }
        landespokaleUebernehmen(ergebnis.pokale)
        UserDefaults.standard.set(Date.now, forKey: schluessel)
    }

    /// Pokalspiele aus den FuPa-Kalendern übernehmen: je Pokal zusammenführen (aus allen Ligen),
    /// in Runden einteilen und speichern. Neue Pokale erscheinen automatisch in der App.
    private func landespokaleUebernehmen(_ neueSpiele: [Spiel]) {
        for (pokalID, spiele) in Dictionary(grouping: neueSpiele, by: \.ligaID) {
            Pokal.landespokalMerken(pokalID.components(separatedBy: "|").last ?? pokalID)
            var nachPaarung: [String: Spiel] = [:]
            for spiel in (geladen[pokalID] ?? Self.ausDatei(pokalID)?.spiele ?? []) + spiele {
                let schluessel = spiel.heim + "|" + spiel.gast
                // Mit Ergebnis gewinnt; sonst der neuere Eintrag
                if let vorhanden = nachPaarung[schluessel], vorhanden.beendet, !spiel.beendet { continue }
                nachPaarung[schluessel] = spiel
            }
            let mitRunden = Self.inRunden(nachPaarung.values.sorted { $0.anstoss < $1.anstoss })
            geladen[pokalID] = mitRunden
            stand[pokalID] = .now
            Self.inDatei(Gespeichert(spiele: mitRunden, stand: .now), pokalID)
        }
    }

    /// FuPa nennt keine Rundennamen: Spiele, die nah beieinander liegen (höchstens 6 Tage Abstand), bilden eine Runde.
    /// Einzelne verlegte Spiele kommen zur Runde davor, wenn keines der beiden Teams dort schon gespielt hat.
    private static func inRunden(_ spiele: [Spiel]) -> [Spiel] {
        var gruppen: [[Spiel]] = []
        var letztes: Date?
        for spiel in spiele {
            if letztes.map({ spiel.anstoss.timeIntervalSince($0) > 6 * 24 * 3600 }) ?? true { gruppen.append([]) }
            gruppen[gruppen.count - 1].append(spiel)
            letztes = spiel.anstoss
        }
        // Kleine Gruppen (1–2 Spiele) auf verlegte Spiele prüfen
        var i = 1
        while i < gruppen.count {
            let vorher = Set(gruppen[i - 1].flatMap { [$0.heim, $0.gast] })
            let verlegt = gruppen[i].count <= 2 && gruppen[i].allSatisfy { !vorher.contains($0.heim) && !vorher.contains($0.gast) }
            if verlegt {
                gruppen[i - 1].append(contentsOf: gruppen[i])
                gruppen.remove(at: i)
            } else {
                i += 1
            }
        }
        return gruppen.enumerated().flatMap { index, gruppe in
            gruppe.map { spiel in
                Spiel(id: spiel.id, ligaID: spiel.ligaID, ligaName: spiel.ligaName, anstoss: spiel.anstoss,
                      heim: spiel.heim, gast: spiel.gast, toreHeim: spiel.toreHeim, toreGast: spiel.toreGast,
                      beendet: spiel.beendet, spieltag: index + 1, runde: String(localized: "Runde \(index + 1)"), ort: spiel.ort,
                      entscheidung: spiel.entscheidung)
            }
        }
    }

    /// Gespeicherte Landespokale verwerfen (nach einer verbesserten Namenszuordnung) – sie werden danach neu geladen
    func landespokaleZuruecksetzen() {
        for pokal in Pokal.landespokale {
            geladen[pokal.id] = nil
            stand[pokal.id] = nil
            try? FileManager.default.removeItem(at: Self.dateiURL(pokal.id))
        }
        for liga in Ligenverzeichnis.laender.flatMap(\.ligen) where liga.landCode == "DE" {
            UserDefaults.standard.removeObject(forKey: "pokaleGeladen-" + liga.id)
        }
    }

    /// Wurde der Abruf nur abgebrochen (z. B. Seite geschlossen)?
    static func istAbbruch(_ fehler: Error) -> Bool {
        if fehler is CancellationError { return true }
        if let url = fehler as? URLError, url.code == .cancelled { return true }
        return false
    }

    // MARK: - Auswerten

    /// Liga-ID eines Vereins, falls es dafür Spielplandaten gibt
    func ligaID(fuer verein: Verein) -> String? {
        let id = verein.land + "|" + verein.liga
        return quelle(fuer: id) != nil ? id : nil
    }

    /// Alle Spiele eines Teams in seiner Liga, zeitlich sortiert
    func spiele(von team: String, ligaID: String) -> [Spiel] {
        (spiele[ligaID] ?? []).filter { $0.heim == team || $0.gast == team }
    }

    /// Form der letzten 5 Spiele (ältestes zuerst, neuestes rechts)
    func form(von team: String, ligaID: String) -> [Spiel.Ausgang] {
        Array(spiele(von: team, ligaID: ligaID).compactMap { $0.ausgang(fuer: team) }.suffix(5))
    }

    enum Fehler: LocalizedError {
        case schluesselUngueltig, zuVieleAnfragen, server(Int)
        var errorDescription: String? {
            switch self {
            case .schluesselUngueltig: String(localized: "Der Spielplan-Dienst verweigert den Zugriff auf diese Liga.")
            case .zuVieleAnfragen: String(localized: "Zu viele Anfragen – bitte in einer Minute erneut versuchen.")
            case .server(let code): String(localized: "Der Spielplan-Dienst antwortet nicht (Fehler \(code)).")
            }
        }
    }

    // MARK: - Hilfsfunktionen

    static func abrufen(_ url: URL) async throws -> Data {
        var anfrage = URLRequest(url: url, timeoutInterval: 30)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        let (daten, antwort) = try await URLSession.shared.data(for: anfrage)
        let code = (antwort as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return daten
        case 400, 401, 403: throw Fehler.schluesselUngueltig
        case 429: throw Fehler.zuVieleAnfragen
        default: throw Fehler.server(code)
        }
    }

    /// Vereine einer Liga als Kandidaten für den Namensabgleich
    static func kandidaten(fuer ligaID: String) -> [Verein] {
        let teile = ligaID.components(separatedBy: "|")
        // Europapokale: Vereine aus allen Ländern
        if teile.first == "EU" { return Vereinsverzeichnis.alle }
        let inLiga = Vereinsverzeichnis.alle.filter { $0.land == teile.first && $0.liga == teile.last }
        // Auf- und Absteiger: zusätzlich alle Vereine des Landes
        return inLiga + Vereinsverzeichnis.alle.filter { $0.land == teile.first && $0.liga != teile.last }
    }

    /// Ordnet alle Mannschaftsnamen einer Quelle auf einmal zu. Landen zwei verschiedene Namen beim selben Verein
    /// (z. B. „Paris SG“ und „Paris FC“), ist eine Zuordnung falsch: Dann behält nur der Name den Verein, der genau
    /// zu ihm passt – die übrigen bleiben, wie die Quelle sie schreibt. So landet kein Ergebnis beim falschen Spiel.
    nonisolated static func namenZuordnen(_ namen: Set<String>, _ kandidaten: [Verein]) -> [String: String] {
        var zuordnung = Dictionary(uniqueKeysWithValues: namen.map { ($0, name($0, kandidaten)) })
        let vereinsnamen = Set(kandidaten.map(\.name))
        let nachVerein = Dictionary(grouping: zuordnung.filter { vereinsnamen.contains($0.value) }, by: \.value)
        for (verein, paare) in nachVerein where paare.count > 1 {
            let eintrag = kandidaten.first { $0.name == verein }
            let genau = paare.filter { paar in
                let w = NamensAbgleich.woerter(paar.key)
                return ([verein] + (eintrag?.aliase ?? [])).contains { NamensAbgleich.woerter($0) == w }
            }
            for paar in paare where !(genau.count == 1 && genau[0].key == paar.key) {
                zuordnung[paar.key] = paar.key
            }
        }
        return zuordnung
    }

    /// Name aus dem Verzeichnis, falls der Verein zugeordnet werden kann
    nonisolated static func name(_ apiName: String, _ kandidaten: [Verein], pokal: Bool = false) -> String {
        // Pokale: Vereine aller Spielklassen treffen aufeinander – direkt unter allen suchen (ein exakter Name gewinnt)
        if pokal { return NamensAbgleich.verein(fuer: apiName, aus: kandidaten)?.name ?? apiName }
        // Europapokale (Vereine aller Länder): direkt unter allen suchen – sonst gewinnt die zufällig erste Liga
        // (z. B. „Union Saint-Gilloise“ → Union Berlin über den Beinamen „Union“)
        guard kandidaten.first?.land == kandidaten.last?.land else {
            return NamensAbgleich.verein(fuer: apiName, aus: kandidaten)?.name ?? apiName
        }
        // Ligen: erst nur in der eigenen Liga suchen (vorne in der Liste), dann im ganzen Land
        let ligaKandidaten = Array(kandidaten.prefix { $0.liga == kandidaten.first?.liga })
        if let verein = NamensAbgleich.verein(fuer: apiName, aus: ligaKandidaten) { return verein.name }
        // Abkürzungen der Dienste („Sp Gijon“, „Raith Rvs“, „A. Lustenau“, „Halmstad“): markantes Wort innerhalb der Liga –
        // nur bei Ligen eines Landes (bei Europapokalen stehen Vereine aller Länder in der Liste)
        if let verein = NamensAbgleich.markantesWort(apiName, aus: ligaKandidaten) {
            return verein.name
        }
        return NamensAbgleich.verein(fuer: apiName, aus: kandidaten)?.name ?? apiName
    }

    nonisolated static func datumAusISO(_ text: String) -> Date? {
        let formatierer = ISO8601DateFormatter()
        if let datum = formatierer.date(from: text) { return datum }
        formatierer.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatierer.date(from: text)
    }

    // MARK: - Zwischenspeicher (für ohne Internet)

    private struct Gespeichert: Codable {
        let spiele: [Spiel]
        let stand: Date
        /// Quelle, die bei der Frischeprüfung gewonnen hat (fehlt in älteren Dateien)
        var quelle: String? = nil
    }

    private static func dateiURL(_ id: String) -> URL {
        URL.cachesDirectory.appending(path: "Spielplan").appending(path: id.replacingOccurrences(of: "|", with: "_").replacingOccurrences(of: "/", with: "-") + ".json")
    }

    private static func ausDatei(_ id: String) -> Gespeichert? {
        guard let daten = try? Data(contentsOf: dateiURL(id)),
              let gespeichert = try? JSONDecoder().decode(Gespeichert.self, from: daten) else { return nil }
        // Nationalmannschaften in der Sprache des iPhones – das Datenpaket entsteht auf GitHub mit englischen Ländernamen
        guard id.hasPrefix("INT|") else { return gespeichert }
        let spiele = gespeichert.spiele.map {
            Turnier.mitNamen($0, heim: Nationalteams.vereinheitlicht($0.heim), gast: Nationalteams.vereinheitlicht($0.gast))
        }
        return Gespeichert(spiele: spiele, stand: gespeichert.stand, quelle: gespeichert.quelle)
    }

    private static func inDatei(_ inhalt: Gespeichert, _ id: String) {
        let url = dateiURL(id)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let daten = try? JSONEncoder().encode(inhalt) { try? daten.write(to: url, options: .atomic) }
    }

    // MARK: - Selbst gesetzte Termine

    /// Spiele je Liga – mit selbst gesetzten Terminen. Partien ohne Spielplan (z. B. nur aus der Kreuztabelle),
    /// denen ein Termin gegeben wurde, stehen hier als eigene Spiele.
    var spiele: [String: [Spiel]] {
        guard !eigeneTermine.isEmpty else { return geladen }
        var ergebnis = geladen
        let nachLiga = Dictionary(grouping: eigeneTermine) { $0.key.components(separatedBy: "#").first ?? "" }
        for (ligaID, termine) in nachLiga {
            var liste = (geladen[ligaID] ?? []).map { spiel in
                eigeneTermine[Self.terminSchluessel(ligaID, spiel.heim, spiel.gast)].map { spiel.mitAnstoss($0) } ?? spiel
            }
            // Termine für Partien, die (noch) in keinem Spielplan stehen
            for (schluessel, datum) in termine {
                let teile = schluessel.components(separatedBy: "#")
                guard teile.count == 3, !liste.contains(where: { $0.heim == teile[1] && $0.gast == teile[2] }) else { continue }
                let paarung = paarungen[ligaID]?.first { $0.heim == teile[1] && $0.gast == teile[2] }
                let ligaName = ligaID.components(separatedBy: "|").last ?? ""
                liste.append(Spiel(id: "eigen-" + schluessel, ligaID: ligaID, ligaName: ligaName, anstoss: datum,
                                   heim: teile[1], gast: teile[2], toreHeim: paarung?.toreHeim, toreGast: paarung?.toreGast,
                                   beendet: paarung?.gespielt ?? false, spieltag: nil))
            }
            ergebnis[ligaID] = liste.sorted { $0.anstoss < $1.anstoss }
        }
        return ergebnis
    }

    /// Jedes Spiel mit Termin aus allen Quellen – auch aus der CSV-Datei oder openfootball,
    /// wenn die Hauptquelle einer Liga eine Partie nicht kennt (für „Spiele in der Nähe“)
    var alleSpieleMitTermin: [Spiel] {
        let haupt = spiele
        var ergebnis = Array(haupt.values.joined())
        for (ligaID, weitere) in [eigene, zweitquelle].flatMap({ $0 }) {
            let bekannt = Set((haupt[ligaID] ?? []).map { $0.heim + "|" + $0.gast })
            ergebnis += weitere.filter { !bekannt.contains($0.heim + "|" + $0.gast) }.map { spiel in
                eigeneTermine[Self.terminSchluessel(ligaID, spiel.heim, spiel.gast)].map { spiel.mitAnstoss($0) } ?? spiel
            }
        }
        // Doppelte (gleiche Partie aus CSV und openfootball) nur einmal
        var gesehen = Set<String>()
        return ergebnis.filter { gesehen.insert($0.ligaID + "|" + $0.heim + "|" + $0.gast).inserted }
    }

    // MARK: - Datenquellen (für die Übersicht in den Einstellungen)

    /// Woher die Termine einer Liga kommen, z. B. „OpenLigaDB“ – `nil`, wenn es keinen Spielplan gibt
    func termineQuelle(_ ligaID: String) -> String? {
        // Nach der Frischeprüfung steht im Spielplan selbst, welche Quelle gewonnen hat (einmal lesen, dann merken)
        if quellenCache[ligaID] == nil { quellenCache[ligaID] = .some(Self.ausDatei(ligaID)?.quelle) }
        if let gespeichert = quellenCache[ligaID] ?? nil { return Self.quellenName(gespeichert) }
        switch quelle(fuer: ligaID) {
        case .openLigaDB: return entdeckt[ligaID] != nil ? String(localized: "OpenLigaDB (automatisch gefunden)") : "OpenLigaDB"
        case .openfootball: return "openfootball"
        case .fixtureDownload: return "fixturedownload.com"
        case .footballDataCoUk: return String(localized: "football-data.co.uk (nur Ergebnisse)")
        case .fupa: return "FuPa"
        case .kalender: return Self.kalenderQuellenName(ligaID)
        case .wikipediaPokal: return "Wikipedia"
        case .turnier: return "OpenLigaDB & Wikipedia"
        case .eigeneDatei: return String(localized: "CSV-Datei")
        case nil: return nil
        }
    }

    /// Anzeigename einer Quellen-Kennung
    nonisolated static func quellenName(_ kennung: String) -> String {
        switch kennung {
        case "openLigaDB", "openLigaDBCommunity": "OpenLigaDB"
        case "openfootball": "openfootball"
        case "fixtureDownload": "fixturedownload.com"
        case "footballDataCoUk": String(localized: "football-data.co.uk (nur Ergebnisse)")
        case "footballDataOrg": "football-data.org"
        case "fupa": "FuPa"
        case "kalender": "fixtur.es / fotball.no"
        case "wikipediaPokal": "Wikipedia"
        default: kennung
        }
    }

    /// Hat die Liga zusätzlich einen CSV-Spielplan, obwohl ein Dienst die Hauptquelle ist?
    func hatCSVErgaenzung(_ ligaID: String) -> Bool {
        if case .eigeneDatei = quelle(fuer: ligaID) { return false }
        return eigene[ligaID] != nil
    }

    /// Anzahl selbst festgelegter Termine einer Liga
    func anzahlEigeneTermine(_ ligaID: String) -> Int {
        eigeneTermine.keys.filter { $0.hasPrefix(ligaID + "#") }.count
    }

    static func terminSchluessel(_ ligaID: String, _ heim: String, _ gast: String) -> String {
        ligaID + "#" + heim + "#" + gast
    }

    /// Selbst gesetzter Termin einer Partie (falls vorhanden)
    func eigenerTermin(ligaID: String, heim: String, gast: String) -> Date? {
        eigeneTermine[Self.terminSchluessel(ligaID, heim, gast)]
    }

    /// Termin einer Partie selbst festlegen – `nil` nimmt die eigene Angabe zurück (dann gilt wieder die Quelle)
    func terminSetzen(_ datum: Date?, ligaID: String, heim: String, gast: String) {
        eigeneTermine[Self.terminSchluessel(ligaID, heim, gast)] = datum
        Self.termineSpeichern(eigeneTermine)
    }

    private static var termineURL: URL { URL.applicationSupportDirectory.appending(path: "Eigene-Termine.json") }

    private static func termineLaden() -> [String: Date] {
        guard let daten = try? Data(contentsOf: termineURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Date].self, from: daten)) ?? [:]
    }

    private static func termineSpeichern(_ termine: [String: Date]) {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        if let daten = try? JSONEncoder().encode(termine) { try? daten.write(to: termineURL, options: .atomic) }
    }

    // MARK: - Eigene Spielpläne (CSV)

    /// Hat diese Liga einen selbst importierten Spielplan?
    func hatEigenenSpielplan(_ ligaID: String) -> Bool { eigene[ligaID] != nil }

    /// Übernimmt importierte Spiele – ein erneuter Import ersetzt den alten Spielplan der Liga komplett.
    /// Gibt zurück, wie viele Ergebnisse aus der Wikipedia-Kreuztabelle ergänzt wurden.
    @discardableResult
    func eigenenSpielplanSpeichern(_ neu: [Spiel], ligaID: String) -> Int {
        let sortiert = neu.sorted { $0.anstoss < $1.anstoss }
        eigene[ligaID] = sortiert
        let zugeordnet = ergebnisseZuordnen(sortiert, ligaID: ligaID)
        geladen[ligaID] = zugeordnet.spiele
        stand[ligaID] = .now
        fehler[ligaID] = nil
        let url = Self.eigeneURL(ligaID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let daten = try? JSONEncoder().encode(Eigener(ligaID: ligaID, spiele: sortiert, stand: .now)) {
            try? daten.write(to: url, options: .atomic)
        }
        return zugeordnet.ergaenzt
    }

    // MARK: - Ergebnisse aus der Kreuztabelle

    /// Neue Kreuztabelle einer Liga übernehmen (kommt mit der Tabelle von Wikipedia)
    func paarungenSetzen(_ neu: [Paarung], ligaID: String) {
        guard paarungen[ligaID] != neu else { return }
        paarungen[ligaID] = neu
        // Eigenen Spielplan gleich mit den neuen Ergebnissen auffrischen
        if let eigen = eigene[ligaID] {
            geladen[ligaID] = ergebnisseZuordnen(eigen, ligaID: ligaID).spiele
        }
    }

    /// Ergänzt bei Spielen ohne Ergebnis das Ergebnis der passenden Paarung (gleiches Heim- und Gastteam).
    /// Ergebnisse, die schon in der CSV-Datei stehen, haben Vorrang.
    private func ergebnisseZuordnen(_ liste: [Spiel], ligaID: String) -> (spiele: [Spiel], ergaenzt: Int) {
        let bekannt = (paarungen[ligaID] ?? []).filter(\.gespielt)
        guard !bekannt.isEmpty else { return (liste, 0) }
        func gleich(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        var ergaenzt = 0
        let neu = liste.map { spiel -> Spiel in
            guard spiel.toreHeim == nil,
                  let p = bekannt.first(where: { gleich($0.heim, spiel.heim) && gleich($0.gast, spiel.gast) }) else { return spiel }
            ergaenzt += 1
            return Spiel(id: spiel.id, ligaID: spiel.ligaID, ligaName: spiel.ligaName, anstoss: spiel.anstoss,
                         heim: spiel.heim, gast: spiel.gast, toreHeim: p.toreHeim, toreGast: p.toreGast,
                         beendet: true, spieltag: spiel.spieltag, runde: spiel.runde, ort: spiel.ort, entscheidung: spiel.entscheidung)
        }
        return (neu, ergaenzt)
    }

    // MARK: - Alle Begegnungen eines Vereins (für die Seite „Spiele“)

    /// Alle Heim- und Auswärtsspiele eines Vereins in seiner Liga – auch ohne Datum.
    /// Grundlage sind die Vereine der Liga (jeder gegen jeden, Hin- und Rückspiel). Ergänzt werden:
    /// - Datum und Spieltag: zuerst vom Dienst (API), sonst aus der eigenen CSV-Datei
    /// - Ergebnis: zuerst vom Dienst, sonst aus der Kreuztabelle (Wikipedia), sonst aus der CSV-Datei
    func begegnungen(von team: String, liga: Liga) -> [Begegnung] {
        func gleich(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        let ausDienst: [Spiel] = {
            if case .eigeneDatei = quelle(fuer: liga.id) { return [] }
            return spiele[liga.id] ?? []
        }()
        let ausCSV = eigene[liga.id] ?? []
        let ausZweitquelle = zweitquelle[liga.id] ?? []
        let ausTabelle = paarungen[liga.id] ?? []

        // Gegner: Vereine der Liga, dazu Teams aus der Kreuztabelle (falls die Liste der Liga noch nicht aktuell ist)
        var gegner = liga.vereine.map(\.name).filter { !gleich($0, team) }
        for p in ausTabelle where gleich(p.heim, team) || gleich(p.gast, team) {
            let anderer = gleich(p.heim, team) ? p.gast : p.heim
            if !gegner.contains(where: { gleich($0, anderer) }) { gegner.append(anderer) }
        }

        func begegnung(heim: String, gast: String) -> Begegnung {
            let dienst = ausDienst.first { gleich($0.heim, heim) && gleich($0.gast, gast) }
            let zweit = ausZweitquelle.first { gleich($0.heim, heim) && gleich($0.gast, gast) }
            let csv = ausCSV.first { gleich($0.heim, heim) && gleich($0.gast, gast) }
            let tabelle = ausTabelle.first { gleich($0.heim, heim) && gleich($0.gast, gast) && $0.gespielt }
            var tore: (Int, Int)?
            if let dienst, dienst.beendet, let h = dienst.toreHeim, let g = dienst.toreGast { tore = (h, g) }
            else if let tabelle, let h = tabelle.toreHeim, let g = tabelle.toreGast { tore = (h, g) }
            else if let zweit, zweit.beendet, let h = zweit.toreHeim, let g = zweit.toreGast { tore = (h, g) }
            else if let csv, let h = csv.toreHeim, let g = csv.toreGast { tore = (h, g) }
            let eigen = eigenerTermin(ligaID: liga.id, heim: heim, gast: gast)
            return Begegnung(heim: heim, gast: gast,
                             datum: eigen ?? dienst?.anstoss ?? zweit?.anstoss ?? csv?.anstoss,
                             spieltag: dienst?.spieltag ?? zweit?.spieltag ?? csv?.spieltag,
                             toreHeim: tore?.0, toreGast: tore?.1,
                             datumAusCSV: eigen == nil && dienst == nil && zweit == nil && csv != nil,
                             datumEigen: eigen != nil)
        }
        return gegner.flatMap { [begegnung(heim: team, gast: $0), begegnung(heim: $0, gast: team)] }
    }

    /// Paarungen eines Vereins aus der Kreuztabelle
    func paarungen(von team: String, ligaID: String) -> [Paarung] {
        (paarungen[ligaID] ?? []).filter { $0.heim == team || $0.gast == team }
    }

    private struct Eigener: Codable {
        let ligaID: String
        let spiele: [Spiel]
        let stand: Date
    }

    /// Eigene Spielpläne liegen dauerhaft in „Application Support“ (nicht im Zwischenspeicher, den iOS leeren darf)
    private static var eigenerOrdner: URL { URL.applicationSupportDirectory.appending(path: "Spielplan-Eigene") }

    private static func eigeneURL(_ id: String) -> URL {
        eigenerOrdner.appending(path: id.replacingOccurrences(of: "|", with: "_").replacingOccurrences(of: "/", with: "-") + ".json")
    }

    private static func eigeneLaden() -> [String: [Spiel]] {
        let dateien = (try? FileManager.default.contentsOfDirectory(at: eigenerOrdner, includingPropertiesForKeys: nil)) ?? []
        var ergebnis: [String: [Spiel]] = [:]
        for datei in dateien {
            if let daten = try? Data(contentsOf: datei), let eigener = try? JSONDecoder().decode(Eigener.self, from: daten) {
                ergebnis[eigener.ligaID] = eigener.spiele
            }
        }
        return ergebnis
    }

    private static func eigeneStand(_ id: String) -> Date? {
        guard let daten = try? Data(contentsOf: eigeneURL(id)) else { return nil }
        return (try? JSONDecoder().decode(Eigener.self, from: daten))?.stand
    }
}

/// Ein Spiel eines Vereins für die Seite „Spiele“ – mit Datum und Ergebnis, soweit bekannt
struct Begegnung: Identifiable, Hashable {
    let heim: String
    let gast: String
    var datum: Date?
    var spieltag: Int?
    var toreHeim: Int?
    var toreGast: Int?
    /// Termin stammt aus der eigenen CSV-Datei (nicht von einem Dienst)
    var datumAusCSV = false
    /// Termin wurde selbst festgelegt
    var datumEigen = false

    var id: String { heim + "|" + gast }
    var gespielt: Bool { toreHeim != nil && toreGast != nil }

    var ergebnis: String? {
        guard let toreHeim, let toreGast else { return nil }
        return "\(toreHeim):\(toreGast)"
    }

    /// Ergebnis aus Sicht eines Teams
    func ausgang(fuer team: String) -> Spiel.Ausgang? {
        guard let toreHeim, let toreGast else { return nil }
        let eigene = team == heim ? toreHeim : toreGast
        let fremde = team == heim ? toreGast : toreHeim
        if eigene > fremde { return .sieg }
        if eigene < fremde { return .niederlage }
        return .unentschieden
    }
}
