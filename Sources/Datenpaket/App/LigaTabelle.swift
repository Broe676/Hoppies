import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// Eine Zeile der Tabelle, z. B. "1. Borussia Dortmund 10 7 3 0 17:7 24"
nonisolated struct TabellenZeile: Codable, Identifiable, Hashable {
    let rang: Int
    /// Name wie in der Tabelle
    let name: String
    /// Wikipedia-Artikel (für die Zuordnung zum Vereinsverzeichnis)
    let artikel: String
    let siege: Int
    let unentschieden: Int
    let niederlagen: Int
    let tore: Int
    let gegentore: Int
    let abzug: Int
    /// Tabellenzone laut Wikipedia (Aufstieg, Champions League, Abstieg …) – fehlt bei älteren Speicherständen
    var zone: TabellenZone? = nil

    var id: String { "\(rang)|\(name)" }

    /// Dieselbe Zeile mit anderer Platzierung
    func mitRang(_ neuerRang: Int) -> TabellenZeile {
        TabellenZeile(rang: neuerRang, name: name, artikel: artikel, siege: siege, unentschieden: unentschieden,
                      niederlagen: niederlagen, tore: tore, gegentore: gegentore, abzug: abzug, zone: zone)
    }
    var spiele: Int { siege + unentschieden + niederlagen }
    var punkte: Int { siege * 3 + unentschieden - abzug }
    var differenz: Int { tore - gegentore }

    /// Passender Verein aus dem Verzeichnis (für Wappen und Vereinsseite)
    @MainActor
    func verein(land: String, wiki: String) -> Verein? {
        verein(land: land, wiki: wiki, aus: Vereinsverzeichnis.alle)
    }

    /// Wie oben, aber mit mitgegebener Kopie des Verzeichnisses – für die Auswertung im Hintergrund
    func verein(land: String, wiki: String, aus alle: [Verein]) -> Verein? {
        // 1. gleicher Schlüssel, 2. gleicher Name (Groß-/Kleinschreibung egal), 3. gleicher Wikipedia-Artikel im selben Land
        let schluessel = "\(wiki):\(artikel)|\(name)"
        let praefix = "\(wiki):\(artikel)|"
        let klein = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Gleicher Name: zuerst im selben Land (Al-Ahli gibt es in Saudi-Arabien, Katar und Ägypten)
        return alle.first { $0.schluessel == schluessel }
            ?? (klein.isEmpty ? nil : alle.first { $0.land == land && $0.name.lowercased() == klein } ?? alle.first { $0.name.lowercased() == klein })
            ?? alle.first { $0.land == land && $0.schluessel?.hasPrefix(praefix) == true }
    }
}

/// Zonen einer Tabelle – Farben und Bedeutung für die Legende
nonisolated enum TabellenZone: String, Codable, CaseIterable {
    case meister, aufstieg, aufstiegsrelegation, championsLeague, europaLeague, conferenceLeague, kontinental, kontinentalZwei,
         meisterrunde, abstiegsrunde, abstiegsrelegation, abstieg

    var titel: String {
        switch self {
        case .meister: String(localized: "Meister")
        case .aufstieg: String(localized: "Aufstieg")
        case .aufstiegsrelegation: String(localized: "Aufstiegsrelegation")
        case .championsLeague: String(localized: "Champions League")
        case .europaLeague: String(localized: "Europa League")
        case .conferenceLeague: String(localized: "Conference League")
        case .kontinental: String(localized: "Internationaler Wettbewerb")
        case .kontinentalZwei: String(localized: "Internationaler Wettbewerb (2. Stufe)")
        case .meisterrunde: String(localized: "Meisterrunde")
        case .abstiegsrunde: String(localized: "Abstiegsrunde")
        case .abstiegsrelegation: String(localized: "Abstiegsrelegation")
        case .abstieg: String(localized: "Abstieg")
        }
    }

    /// Anmerkung der deutschen Wikipedia („CL“, „(ECL)“, „{{Gefallen}}“ …), sonst die Zeilenfarbe
    static func aus(anmerkung: String, farbe: String?) -> TabellenZone? {
        let a = anmerkung.replacingOccurrences(of: " ", with: "")
        if a.contains("(ECL)") || a.contains("ECL") { return .conferenceLeague }
        if a.contains("CL") { return .championsLeague }
        if a.contains("EL") { return .europaLeague }
        // Vorlagen werden mal groß, mal klein geschrieben ({{Gestiegen}} / {{gestiegen}})
        let klein = a.lowercased()
        if klein.contains("({{gestiegen}})") { return .aufstiegsrelegation }
        if klein.contains("{{gestiegen}}") { return .aufstieg }
        if klein.contains("({{gefallen}})") { return .abstiegsrelegation }
        if klein.contains("{{gefallen}}") { return .abstieg }
        if a.hasPrefix("M") { return .meister }
        // Kurze Farbangaben („cfc“) auf sechs Stellen bringen („ccffcc“)
        let sechs = farbe.map { f in f.count == 3 ? f.map { "\($0)\($0)" }.joined() : f }
        switch sechs?.lowercased() {
        case "ccffcc", "ccffcc;": return .aufstieg
        case "ccccff": return .aufstiegsrelegation
        case "ffc7a3": return .europaLeague
        case "ffdac2": return .conferenceLeague
        case "fffccc": return .abstiegsrelegation
        case "ffcccc": return .abstieg
        default: return nil
        }
    }

    /// Zone passend zur Tabellenposition: Play-offs in der oberen Hälfte sind Aufstiegs-, in der unteren Abstiegsrelegation;
    /// „Meister“ gibt es nur auf Platz 1 (sonst z. B. Meister des Vorjahrs oder einer Hinrunde)
    static func nachPosition(_ zone: TabellenZone?, platz: Int, anzahl: Int) -> TabellenZone? {
        guard let zone else { return nil }
        let oben = platz * 2 <= anzahl
        switch zone {
        case .abstiegsrelegation where oben: return .aufstiegsrelegation
        case .aufstiegsrelegation where !oben: return .abstiegsrelegation
        case .meister where platz != 1: return nil
        // Abstieg in der oberen bzw. Aufstieg in der unteren Hälfte ergibt keinen Sinn (z. B. Vorrunden geteilter Ligen)
        case .abstieg where oben, .aufstieg where !oben: return nil
        default: return zone
        }
    }

    /// Erklärungstext der englischen Wikipedia („Qualification for the Champions League …“, „Relegation to …“)
    static func aus(englisch text: String) -> TabellenZone? {
        let t = text.lowercased()
        // Keine Zone: nicht aufstiegsberechtigt (z. B. Reserveteams), Lizenz verweigert, disqualifiziert, zurückgezogen
        if ["ineligible", "not eligible", "denied license", "denied licence", "disqualified", "withdrew", "excluded"].contains(where: t.contains) {
            return nil
        }
        // Geteilte Ligen: Meister- und Abstiegsrunde (z. B. Malta „Top Six“/„Play-Out“, Ecuador „hexagonal“)
        let meisterrunde = ["championship round", "championship group", "championship hexagonal", "championship pool", "championship stage",
                            "championship play-off", "championship playoff", "top six", "top 6", "top eight", "top 8", "upper group", "upper half"]
        let abstiegsrunde = ["relegation round", "relegation group", "relegation hexagonal", "relegation pool", "relegation stage",
                             "play-out", "playout", "lower group", "lower half"]
        if meisterrunde.contains(where: t.contains) { return .meisterrunde }
        if abstiegsrunde.contains(where: t.contains) { return .abstiegsrunde }
        // Wettbewerbe der anderen Kontinente zuerst – sonst würde „CONCACAF Champions Cup“ als Meister gelten.
        // Zuerst die zweite Stufe („AFC Champions League Two“ enthält auch „afc champions“)
        let kontinentalZwei = ["champions league two", "afc cup", "afc challenge", "sudamericana", "caf confederation",
                               "central american cup", "caribbean cup"]
        if kontinentalZwei.contains(where: t.contains) { return .kontinentalZwei }
        let kontinental = ["concacaf", "libertadores", "sudamericana", "afc champions", "afc cup", "caf champions",
                           "ofc champions", "champions cup", "leagues cup"]
        if kontinental.contains(where: t.contains) { return .kontinental }
        if t.contains("champions league") { return .championsLeague }
        if t.contains("europa league") { return .europaLeague }
        if t.contains("conference league") { return .conferenceLeague }
        if t.contains("play-off") || t.contains("playoff") {
            return t.contains("relegation") ? .abstiegsrelegation : .aufstiegsrelegation
        }
        if t.contains("relegation") || t.contains("relegated") { return .abstieg }
        if t.contains("promotion") || t.contains("promoted") { return .aufstieg }
        // Nur der Titel selbst: „League champions“, „Champions“, „Supporters' Shield“
        if t.contains("supporters' shield") || t.range(of: #"(^|\W)champions?(\W|$)"#, options: .regularExpression) != nil,
           !t.contains("qualification") {
            return .meister
        }
        return nil
    }
}

/// Tabelle einer Liga (bzw. einer Staffel) mit Zeitpunkt des Abrufs
struct LigaTabelle: Codable {
    let zeilen: [TabellenZeile]
    let abgerufen: Date
    /// Begegnungen aus der Kreuztabelle (nur deutsche Wikipedia, ohne Datum)
    var paarungen: [Paarung]?
}

/// Lädt Tabellen aus den Wikipedia-Saisonseiten und merkt sie sich.
@Observable
final class TabellenDienst {
    static let shared = TabellenDienst()

    /// Tabellen im Speicher, Schlüssel = Liga-ID
    private(set) var tabellen: [String: LigaTabelle] = [:]
    /// Ligen, die gerade geladen werden
    private(set) var laedt: Set<String> = []
    /// Ligen, deren letzter Abruf fehlgeschlagen ist
    private(set) var fehler: Set<String> = []
    /// Ligen, für deren laufende Saison es bei Wikipedia (noch) keine Seite gibt
    private(set) var ohneSaisonseite: Set<String> = []

    /// Nach 3 Stunden wird eine Tabelle beim Öffnen neu geladen
    private static let haltbarkeit: TimeInterval = 3 * 60 * 60

    private init() {}

    /// Nach dem Import des GitHub-Datenpakets: gemerkte Tabellen verwerfen, sie werden aus den neuen Dateien gelesen
    func speicherLeeren() {
        tabellen.removeAll()
        fehler.removeAll()
    }

    /// Wikipedia-Quelle und Staffel zu einer Liga, z. B. "Bayernliga Nord" → (Bayernliga, "Nord")
    static func quelle(fuer liga: Liga) -> (LigaQuelle, String?)? {
        // Längster passender Name gewinnt („Regionalliga Nordost“ ist nicht „Regionalliga Nord“ mit Staffel „ost“)
        guard let quelle = LigaQuelle.alle
            .filter({ q in
                q.land == liga.landCode && q.stufe == liga.stufe && liga.name.hasPrefix(q.liga)
                    && (liga.name.count == q.liga.count || liga.name.dropFirst(q.liga.count).first == " ")
            })
            .max(by: { $0.liga.count < $1.liga.count }) else { return nil }
        let rest = liga.name.dropFirst(quelle.liga.count).trimmingCharacters(in: .whitespaces)
        return (quelle, rest.isEmpty ? nil : rest)
    }

    /// Tabelle laden (aus dem Speicher, wenn sie noch frisch ist).
    /// `nurOhneDaten`: beim Öffnen einer Seite – nur aus dem Internet laden, wenn noch gar nichts gespeichert ist
    /// (aktualisiert wird im nächtlichen Datenabgleich).
    func laden(_ liga: Liga, erzwingen: Bool = false, nurOhneDaten: Bool = false) async {
        let id = liga.id
        // GitHub-Import aktiv: Tabelle kommt aus dem Datenpaket
        if Datenpaket.aktiv {
            if let vorhanden = tabellen[id] ?? Self.ausDatei(id) {
                tabellen[id] = vorhanden
                SpielplanDienst.shared.paarungenSetzen(vorhanden.paarungen ?? [], ligaID: id)
            }
            return
        }
        // Beim Aktualisieren per Hand nicht die gemerkte Seite nehmen
        if erzwingen { await WikipediaSpeicher.shared.leeren() }
        if !erzwingen, let vorhanden = tabellen[id] ?? Self.ausDatei(id) {
            tabellen[id] = vorhanden
            SpielplanDienst.shared.paarungenSetzen(vorhanden.paarungen ?? [], ligaID: id)
            if nurOhneDaten { return }
            // Ältere Speicherstände ohne Kreuztabelle gleich neu laden
            if Date.now.timeIntervalSince(vorhanden.abgerufen) < Self.haltbarkeit, vorhanden.paarungen != nil { return }
        }
        guard !laedt.contains(id), let (quelle, staffel) = Self.quelle(fuer: liga) else { return }
        laedt.insert(id)
        defer { laedt.remove(id) }

        let saison = Saison.aktuell
        guard var text = await LigenAktualisierung.ladeSeite(wiki: quelle.wiki, titel: quelle.titel(fuer: saison)) else {
            // Fehlt die Seite bei Wikipedia (statt eines Verbindungsproblems)? Dann ist es kein Ausfall der Quelle
            if await LigenAktualisierung.seiteVorhanden(wiki: quelle.wiki, titel: quelle.titel(fuer: saison)) == false {
                ohneSaisonseite.insert(id)
            } else {
                Quellenwaechter.ergebnis("wikipediaTabelle", erfolg: false)
            }
            fehler.insert(id)
            return
        }
        ohneSaisonseite.remove(id)
        // Die Saisonseite selbst – die Ergebnis-Matrix steht oft hier, die Tabelle dagegen in einer eingebundenen Vorlage
        let saisonseite = text
        // Englische Seiten binden die Tabelle oft als Vorlage ein („{{2026–27 Russian Premier League table}}“) – dann diese lesen
        if quelle.wiki == "en", TabellenDienst.tabelleAusEnglischerSeite(text).allSatisfy({ $0.spiele == 0 }),
           let vorlage = LigenAktualisierung.treffer(#"\{\{\s*(\d{4}(?:–\d{2})? [^{}|]+ table)\s*(?:\|[^{}]*)?\}\}"#, in: text).first?.first,
           let vorlagenText = await LigenAktualisierung.ladeSeite(wiki: "en", titel: "Template:" + vorlage) {
            text = vorlagenText
        }
        // Auswerten im Hintergrund (große Seiten mit Kreuztabelle)
        let wiki = quelle.wiki, abschnitt = quelle.abschnitt, land = liga.landCode, kandidaten = liga.vereine
        let verzeichnis = Vereinsverzeichnis.alle
        // Unveränderliche Kopie für den Hintergrund – `text` ist oben eine `var` und darf nicht nebenläufig gelesen werden
        let seite = text
        let (gelesen, paarungen) = await Hintergrund.ausfuehren { () -> ([TabellenZeile], [Paarung]) in
            let seiten = seite == saisonseite ? [seite] : [seite, saisonseite]
            let zeilen = wiki == "en"
                ? TabellenDienst.tabelleAusEnglischerSeite(seite)
                : TabellenDienst.tabelleAusDeutscherSeite(seite, abschnitt: abschnitt, staffel: staffel)
            guard !zeilen.isEmpty else { return ([], []) }
            let paarungen = wiki == "de"
                ? Kreuztabelle.auslesen(seite, abschnitt: abschnitt, staffel: staffel, land: land, kandidaten: kandidaten, verzeichnis: verzeichnis)
                : seiten.lazy.map { TabellenDienst.paarungenAusEnglischerSeite($0, land: land, verzeichnis: verzeichnis) }
                    .first { !$0.isEmpty } ?? []
            return (zeilen, paarungen)
        }
        // Deutsche Seiten werden manchmal seltener gepflegt: ist die englische Tabelle weiter (mehr Spiele), deren Zahlen nehmen
        var zeilen = gelesen
        if wiki == "de", staffel == nil, abschnitt == nil, !zeilen.isEmpty,
           let titelEn = await LigenAktualisierung.titel(von: quelle.titel(fuer: saison), wiki: "de", nach: "en"),
           let textEn = await LigenAktualisierung.ladeSeite(wiki: "en", titel: titelEn) {
            var englisch = TabellenDienst.tabelleAusEnglischerSeite(textEn)
            // Tabelle in einer eingebundenen Vorlage („{{2026–27 Ligue 2 table}}“)
            if englisch.allSatisfy({ $0.spiele == 0 }),
               let vorlage = LigenAktualisierung.treffer(#"\{\{\s*(\d{4}–\d{2} [^{}|]+ table)\s*(?:\|[^{}]*)?\}\}"#, in: textEn).first?.first,
               let vorlagenText = await LigenAktualisierung.ladeSeite(wiki: "en", titel: "Template:" + vorlage) {
                englisch = TabellenDienst.tabelleAusEnglischerSeite(vorlagenText)
            }
            if let neuer = TabellenDienst.aktueller(deutsch: zeilen, englisch: englisch, land: land, verzeichnis: verzeichnis) {
                zeilen = neuer
            }
        }
        zeilen = Self.zeilenZuordnen(zeilen, wiki: wiki, land: land, kandidaten: kandidaten, verzeichnis: verzeichnis)
        Quellenwaechter.ergebnis("wikipediaTabelle", erfolg: !zeilen.isEmpty)
        // Nichts gelesen: die zuletzt gespeicherte Tabelle bleibt stehen
        guard !zeilen.isEmpty else {
            fehler.insert(id)
            return
        }
        let tabelle = LigaTabelle(zeilen: zeilen, abgerufen: .now, paarungen: paarungen)
        tabellen[id] = tabelle
        SpielplanDienst.shared.paarungenSetzen(paarungen, ligaID: id)
        fehler.remove(id)
        Self.inDatei(tabelle, id: id)
    }

    // MARK: - Zuordnen

    /// Tabellenzeilen fest den Vereinen DIESER Liga zuordnen. Sonst greift der allgemeine Abgleich daneben:
    /// „KAA Gent“ in der Challenger Pro League ist „KAA Gent U23“, nicht die erste Mannschaft;
    /// „Song Lam Nghe An“ heißt im Verzeichnis „PVFC Sông Lam Nghệ An“; „Al-Faisaly“ gibt es in mehreren Ländern.
    /// Die Zeile bekommt Artikel und Namen aus dem Schlüssel des Vereins (bzw. den Vereinsnamen, wenn sich
    /// mehrere Vereine einen Schlüssel teilen) – angezeigt wird ohnehin der Verein.
    nonisolated static func zeilenZuordnen(_ zeilen: [TabellenZeile], wiki: String, land: String,
                                           kandidaten: [Verein], verzeichnis: [Verein]) -> [TabellenZeile] {
        guard !kandidaten.isEmpty else { return zeilen }
        var frei = kandidaten
        var schluesselAnzahl: [String: Int] = [:]
        for verein in verzeichnis { if let s = verein.schluessel { schluesselAnzahl[s, default: 0] += 1 } }
        func teile(_ v: Verein) -> (artikel: String, name: String)? {
            guard let s = v.schluessel, let doppel = s.firstIndex(of: ":"), let strich = s.lastIndex(of: "|") else { return nil }
            return (String(s[s.index(after: doppel)..<strich]), String(s[s.index(after: strich)...]))
        }
        func passend(_ z: TabellenZeile) -> Verein? {
            let schluessel = "\(wiki):\(z.artikel)|\(z.name)"
            let praefix = "\(wiki):\(z.artikel)|"
            let klein = z.name.lowercased()
            let artikelWoerter = NamensAbgleich.woerter(z.artikel)
            if let v = frei.first(where: { $0.schluessel == schluessel }) { return v }
            if let v = frei.first(where: { $0.name.lowercased() == klein }) { return v }
            if let v = frei.first(where: { $0.schluessel?.hasPrefix(praefix) == true }) { return v }
            if let v = frei.first(where: { teile($0)?.name.lowercased() == klein }) { return v }
            if let v = frei.first(where: { verein in
                guard let t = teile(verein) else { return false }
                return NamensAbgleich.woerter(t.artikel) == artikelWoerter
            }) { return v }
            if let v = NamensAbgleich.verein(fuer: z.name, aus: frei) { return v }
            if let v = NamensAbgleich.verein(fuer: z.artikel, aus: frei) { return v }
            return NamensAbgleich.markantesWort(z.name, aus: frei)
        }
        return zeilen.map { z in
            guard let verein = passend(z) else { return z }
            frei.removeAll { $0.land == verein.land && $0.name == verein.name }
            let neu: (artikel: String, name: String)
            if let t = teile(verein), let s = verein.schluessel, schluesselAnzahl[s, default: 0] <= 1, s.hasPrefix(wiki + ":") {
                neu = t
            } else {
                neu = (z.artikel, verein.name)
            }
            return TabellenZeile(rang: z.rang, name: neu.name, artikel: neu.artikel, siege: z.siege, unentschieden: z.unentschieden,
                                 niederlagen: z.niederlagen, tore: z.tore, gegentore: z.gegentore, abzug: z.abzug, zone: z.zone)
        }
    }

    // MARK: - Auslesen

    /// Deutsche Wikipedia: erste Tabelle der Seite (bzw. der Staffel / des Abschnitts)
    nonisolated static func tabelleAusDeutscherSeite(_ text: String, abschnitt: String?, staffel: String?) -> [TabellenZeile] {
        var bereich = Substring(text)
        if let abschnitt, let start = text.range(of: "\n== " + abschnitt) ?? text.range(of: "\n==" + abschnitt) {
            let rest = text[start.upperBound...]
            bereich = rest[..<(rest.range(of: #"\n==[^=]"#, options: .regularExpression)?.lowerBound ?? rest.endIndex)]
        }

        var aktuelleStaffel: String?
        var zeilen: [TabellenZeile] = []
        var gesehen = Set<String>()
        // Anmerkung („CL“, „{{Gefallen}}“) gilt mit rowspan für mehrere Zeilen
        var uebertrag: (text: String, rest: Int)?
        for zeile in bereich.split(separator: "\n").map(String.init) {
            if let name = LigenAktualisierung.treffer(#"^==\s*Staffel\s+(.*?)\s*==\s*$"#, in: zeile).first?.first {
                aktuelleStaffel = name
                continue
            }
            guard zeile.hasPrefix("{{Fußballtabelle/Zeile"), aktuelleStaffel == staffel else { continue }

            func zahl(_ feld: String) -> Int {
                Int(LigenAktualisierung.treffer(#"\|\s*"# + feld + #"\s*=\s*(-?\d+)"#, in: zeile).first?.first ?? "") ?? 0
            }
            var artikel: String?
            var name: String?
            if let link = LigenAktualisierung.treffer(#"\|\s*Verein\s*=\s*\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: zeile).first {
                artikel = link[0]
                name = link.count > 1 && !link[1].isEmpty ? link[1] : link[0]
            } else if let flagge = LigenAktualisierung.treffer(#"\|\s*Verein\s*=\s*\{\{[A-Z]{2,3}\|Ziel=([^}|]+)"#, in: zeile).first {
                artikel = flagge[0]
                name = flagge[0]
            }
            guard let artikel, let name else { continue }
            let bereinigt = name.trimmingCharacters(in: .whitespaces)
            // Nur die erste Tabelle (Heim-/Auswärtstabellen usw. folgen später)
            guard gesehen.insert(bereinigt).inserted else { continue }
            // Zone: Text nach der Vorlage („|| rowspan="3" | CL“) und die Zeilenfarbe
            var anmerkung = ""
            // Die Vorlage selbst nutzt nur einfache „|“ – die Anmerkung beginnt mit „||“
            if let trenner = zeile.range(of: "||") {
                let rest = String(zeile[trenner.upperBound...])
                let anzahl = Int(LigenAktualisierung.treffer(#"rowspan\s*=\s*"?(\d+)"#, in: rest).first?.first ?? "") ?? 1
                anmerkung = rest.components(separatedBy: "|").last ?? rest
                uebertrag = (anmerkung, anzahl - 1)
            } else if let u = uebertrag, u.rest > 0 {
                anmerkung = u.text
                uebertrag = (u.text, u.rest - 1)
            }
            let farbe = LigenAktualisierung.treffer(#"Farbe\s*=\s*#?([0-9A-Fa-f]{6}|[0-9A-Fa-f]{3})\b"#, in: zeile).first?.first
            zeilen.append(TabellenZeile(
                rang: zahl("Rang"), name: bereinigt,
                artikel: artikel.components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces),
                siege: zahl("S"), unentschieden: zahl("U"), niederlagen: zahl("N"),
                tore: zahl("ET"), gegentore: zahl("GT"), abzug: zahl("Abzug"),
                zone: TabellenZone.aus(anmerkung: anmerkung, farbe: farbe)
            ))
        }
        // Gleiche Platzierung bei Wikipedia (z. B. zweimal „5“) → fortlaufend nummerieren, Reihenfolge wie auf der Seite
        return zeilen.enumerated()
            .sorted { ($0.element.rang, $0.offset) < ($1.element.rang, $1.offset) }
            .enumerated()
            .map { platz, eintrag in eintrag.element.mitRang(platz + 1) }
    }

    /// Englische Wikipedia: Vorlage "Sports table" (team_order, win_XYZ, draw_XYZ …)
    /// Englische Tabelle hat mehr Spiele als die deutsche? Dann deren Zahlen und Reihenfolge – Namen und Artikel
    /// (für Wappen und Vereinsseite) bleiben aus der deutschen Tabelle, die Zonen bleiben an ihren Plätzen.
    /// nil, wenn die englische nicht aktueller ist oder sich nicht alle Vereine sicher zuordnen lassen.
    nonisolated static func aktueller(deutsch: [TabellenZeile], englisch: [TabellenZeile], land: String, verzeichnis: [Verein]) -> [TabellenZeile]? {
        guard englisch.count == deutsch.count,
              englisch.map(\.spiele).reduce(0, +) > deutsch.map(\.spiele).reduce(0, +) else { return nil }
        var nachVerein: [String: TabellenZeile] = [:]
        for zeile in deutsch {
            guard let name = zeile.verein(land: land, wiki: "de", aus: verzeichnis)?.name else { return nil }
            nachVerein[name] = zeile
        }
        // Englische Namen über den normalen Namensabgleich zuordnen („Montpellier HSC“ → „HSC Montpellier“)
        let kandidaten = verzeichnis.filter { nachVerein[$0.name] != nil }
        var ergebnis: [TabellenZeile] = []
        for (i, en) in englisch.enumerated() {
            let verein = en.verein(land: land, wiki: "en", aus: verzeichnis)
                ?? NamensAbgleich.verein(fuer: en.artikel, aus: kandidaten) ?? NamensAbgleich.verein(fuer: en.name, aus: kandidaten)
            guard let name = verein?.name, let de = nachVerein.removeValue(forKey: name) else { return nil }
            ergebnis.append(TabellenZeile(rang: i + 1, name: de.name, artikel: de.artikel, siege: en.siege, unentschieden: en.unentschieden,
                                          niederlagen: en.niederlagen, tore: en.tore, gegentore: en.gegentore, abzug: en.abzug,
                                          zone: deutsch[i].zone))
        }
        return nachVerein.isEmpty ? ergebnis : nil
    }

    nonisolated static func tabelleAusEnglischerSeite(_ text: String) -> [TabellenZeile] {
        let kuerzel = LigenAktualisierung.teamReihenfolge(text)
        guard !kuerzel.isEmpty else { return [] }
        // Werte nur aus der gewählten Tabelle lesen – bei mehreren Tabellen (Gruppen, dann Gesamttabelle)
        // stehen dieselben Kürzel mehrfach auf der Seite
        let tabelle = LigenAktualisierung.ersteSportsTabelle(text)
        let bereich = tabelle.isEmpty ? text : String(tabelle)

        func wert(_ feld: String, _ team: String) -> Int {
            Int(LigenAktualisierung.treffer(#"\|\s*"# + feld + "_" + NSRegularExpression.escapedPattern(for: team) + #"\s*=\s*(-?\d+)"#, in: bereich).first?.first ?? "") ?? 0
        }
        // Kürzel mitführen: Fehlt bei einem Team der Link, dürfen die übrigen nicht verrutschen
        let mitKuerzel = kuerzel.compactMap { team -> (String, TabellenZeile)? in
            guard let link = LigenAktualisierung.treffer(#"\|\s*name_"# + NSRegularExpression.escapedPattern(for: team) + #"\s*=[^\[\n]*\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: bereich).first
                    ?? LigenAktualisierung.treffer(#"\|\s*name_"# + NSRegularExpression.escapedPattern(for: team) + #"\s*=[^\[\n]*\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: text).first
            else { return nil }
            return (team, TabellenZeile(
                rang: 0, name: (link.count > 1 && !link[1].isEmpty ? link[1] : link[0]).trimmingCharacters(in: .whitespaces),
                artikel: link[0].trimmingCharacters(in: .whitespaces),
                siege: wert("win", team), unentschieden: wert("draw", team), niederlagen: wert("loss", team),
                tore: wert("gf", team), gegentore: wert("ga", team), abzug: -(wert("adjust_points", team) + wert("startpoints", team))
            ))
        }
        let zeilen = mitKuerzel.map(\.1)
        // Automatisch berechnete Tabelle: aus den Einzelergebnissen ("match_ABC_DEF=2–1") selbst rechnen
        let ohneWerte = zeilen.allSatisfy { $0.spiele == 0 }
        let gerechnet = ohneWerte ? ausErgebnissen(text, kuerzel: mitKuerzel.map(\.0), zeilen: zeilen) : zeilen
        // Zonen: „result1=CLLS“ (Position) und „text_CLLS=Qualification for the Champions League“ – ohne Kommentare
        let ohneKommentare = bereich.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        var zonen: [Int: TabellenZone] = [:]
        for treffer in LigenAktualisierung.treffer(#"\|\s*result(\d+)\s*=\s*([A-Za-z0-9]+)"#, in: ohneKommentare) {
            guard treffer.count == 2, let position = Int(treffer[0]),
                  let erklaerung = LigenAktualisierung.treffer(#"(?m)\|\s*text_"# + NSRegularExpression.escapedPattern(for: treffer[1]) + #"\s*=\s*(.*)$"#, in: ohneKommentare).first?.first
            else { continue }
            zonen[position] = TabellenZone.aus(englisch: erklaerung)
        }
        // Rang aus der Reihenfolge; Zonen nach Position geradeziehen
        return gerechnet.enumerated().map { index, z in
            TabellenZeile(rang: index + 1, name: z.name, artikel: z.artikel, siege: z.siege, unentschieden: z.unentschieden,
                          niederlagen: z.niederlagen, tore: z.tore, gegentore: z.gegentore, abzug: z.abzug,
                          zone: TabellenZone.nachPosition(zonen[index + 1], platz: index + 1, anzahl: gerechnet.count))
        }
    }

    /// Englische Wikipedia: Ergebnisse aus „match_ABC_DEF = 2–1“ der Vorlage „Sports table“ (gespielte Partien)
    nonisolated static func paarungenAusEnglischerSeite(_ text: String, land: String, verzeichnis: [Verein]) -> [Paarung] {
        let kuerzel = LigenAktualisierung.teamReihenfolge(text)
        guard !kuerzel.isEmpty else { return [] }
        // Kürzel → Name aus dem Vereinsverzeichnis
        var namen: [String: String] = [:]
        for team in kuerzel {
            guard let link = LigenAktualisierung.treffer(#"\|\s*name_"# + NSRegularExpression.escapedPattern(for: team) + #"\s*=[^\[\n]*\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: text).first else { continue }
            let name = (link.count > 1 && !link[1].isEmpty ? link[1] : link[0]).trimmingCharacters(in: .whitespaces)
            let zeile = TabellenZeile(rang: 0, name: name, artikel: link[0].trimmingCharacters(in: .whitespaces),
                                      siege: 0, unentschieden: 0, niederlagen: 0, tore: 0, gegentore: 0, abzug: 0)
            namen[team] = zeile.verein(land: land, wiki: "en", aus: verzeichnis)?.name ?? name
        }
        let block = String(LigenAktualisierung.ersteSportsTabelle(text))
        let ausTabelle = paarungen(in: block, namen: namen)
        if !ausTabelle.isEmpty { return ausTabelle }
        // Sonst die Ergebnis-Matrix („{{#invoke:Sports results“) – dort stehen die Ergebnisse vieler Ligen,
        // deren Tabelle nur Summen enthält. Die Kürzel können sich von denen der Tabelle unterscheiden.
        guard let start = text.range(of: "{{#invoke:sports results", options: .caseInsensitive) else { return [] }
        let rest = text[start.upperBound...]
        let matrix = String(text[start.lowerBound..<(rest.range(of: "{{#invoke:", options: .caseInsensitive)?.lowerBound ?? text.endIndex)])
        var matrixNamen: [String: String] = [:]
        for g in LigenAktualisierung.treffer(#"\|\s*name_([^\s=|]+)\s*=[^\[\n]*\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: matrix) where g.count >= 2 {
            let name = (g.count > 2 && !g[2].isEmpty ? g[2] : g[1]).trimmingCharacters(in: .whitespaces)
            let zeile = TabellenZeile(rang: 0, name: name, artikel: g[1].trimmingCharacters(in: .whitespaces),
                                      siege: 0, unentschieden: 0, niederlagen: 0, tore: 0, gegentore: 0, abzug: 0)
            matrixNamen[g[0]] = zeile.verein(land: land, wiki: "en", aus: verzeichnis)?.name ?? name
        }
        return paarungen(in: matrix, namen: matrixNamen)
    }

    /// „|match_ABC_DEF = 2–1“, auch als Link („|match_EST_SEP=[[Derby|2-0]]“)
    nonisolated private static func paarungen(in block: String, namen: [String: String]) -> [Paarung] {
        LigenAktualisierung.treffer(#"\|\s*match_([^\s_=|]+)_([^\s_=|]+)\s*=\s*(?:\[\[[^\]|]*\|)?\s*(\d+)\s*[–-]\s*(\d+)"#, in: block).compactMap { g in
            guard g.count == 4, let heim = namen[g[0]], let gast = namen[g[1]] else { return nil }
            return Paarung(heim: heim, gast: gast, toreHeim: Int(g[2]), toreGast: Int(g[3]))
        }
    }

    /// Berechnet die Tabelle aus Einzelergebnissen: 3 Punkte für einen Sieg, 1 für ein Unentschieden.
    /// Sortiert nach Punkten, Tordifferenz und erzielten Toren.
    nonisolated private static func ausErgebnissen(_ text: String, kuerzel: [String], zeilen: [TabellenZeile]) -> [TabellenZeile] {
        let block = String(LigenAktualisierung.ersteSportsTabelle(text))
        var werte: [String: (s: Int, u: Int, n: Int, t: Int, g: Int)] = [:]
        for k in kuerzel { werte[k] = (0, 0, 0, 0, 0) }
        for gruppen in LigenAktualisierung.treffer(#"\|\s*match_([^\s_=|]+)_([^\s_=|]+)\s*=\s*(\d+)\s*[–-]\s*(\d+)"#, in: block) {
            guard gruppen.count == 4, let heim = Int(gruppen[2]), let gast = Int(gruppen[3]),
                  werte[gruppen[0]] != nil, werte[gruppen[1]] != nil else { continue }
            werte[gruppen[0]]!.t += heim; werte[gruppen[0]]!.g += gast
            werte[gruppen[1]]!.t += gast; werte[gruppen[1]]!.g += heim
            if heim > gast { werte[gruppen[0]]!.s += 1; werte[gruppen[1]]!.n += 1 }
            else if heim < gast { werte[gruppen[0]]!.n += 1; werte[gruppen[1]]!.s += 1 }
            else { werte[gruppen[0]]!.u += 1; werte[gruppen[1]]!.u += 1 }
        }
        return zip(kuerzel, zeilen).map { k, z in
            let w = werte[k] ?? (0, 0, 0, 0, 0)
            return TabellenZeile(rang: 0, name: z.name, artikel: z.artikel, siege: w.s, unentschieden: w.u,
                                 niederlagen: w.n, tore: w.t, gegentore: w.g, abzug: z.abzug)
        }
        .sorted { ($0.punkte, $0.differenz, $0.tore) > ($1.punkte, $1.differenz, $1.tore) }
    }

    // MARK: - Speichern (für ohne Internet)

    private static func dateiURL(_ id: String) -> URL {
        let sicher = id.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "|", with: "_")
        return URL.cachesDirectory.appending(path: "Tabellen").appending(path: sicher + ".json")
    }

    private static func ausDatei(_ id: String) -> LigaTabelle? {
        guard let daten = try? Data(contentsOf: dateiURL(id)),
              var tabelle = try? JSONDecoder().decode(LigaTabelle.self, from: daten) else { return nil }
        // Nationalmannschaften in der Sprache des iPhones (das Datenpaket hat englische Ländernamen)
        guard id.hasPrefix("INT|") else { return tabelle }
        tabelle = LigaTabelle(zeilen: tabelle.zeilen.map { z in
            TabellenZeile(rang: z.rang, name: Nationalteams.vereinheitlicht(z.name), artikel: z.artikel, siege: z.siege,
                          unentschieden: z.unentschieden, niederlagen: z.niederlagen, tore: z.tore, gegentore: z.gegentore,
                          abzug: z.abzug, zone: z.zone)
        }, abgerufen: tabelle.abgerufen, paarungen: tabelle.paarungen)
        return tabelle
    }

    private static func inDatei(_ tabelle: LigaTabelle, id: String) {
        let url = dateiURL(id)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let daten = try? JSONEncoder().encode(tabelle) {
            try? daten.write(to: url, options: .atomic)
        }
    }
}
