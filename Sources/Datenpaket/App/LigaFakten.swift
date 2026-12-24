import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// Ein Spieler in der Torschützen- oder Vorlagenliste
struct Scorer: Codable, Hashable, Identifiable {
    let rang: Int
    let name: String
    let verein: String
    let wert: Int
    var id: String { "\(rang)|\(name)" }
}

/// Fakten zu einer Liga aus Wikipedia: Steckbrief (Hauptartikel) und laufende Saison (Saisonartikel)
struct LigaFakten: Codable {
    var gegruendet: String?
    var mannschaften: String?
    var verband: String?
    var aktuellerMeister: String?
    var rekordmeister: String?
    var rekordspieler: String?
    var rekordtorschuetze: String?
    /// Aufsteiger aus der Liga darunter
    var aufsteiger: [String] = []
    /// Absteiger aus der Liga darüber
    var vonOben: [String] = []
    var torschuetzen: [Scorer] = []
    var vorlagen: [Scorer] = []
    /// Woher Torjäger und Vorlagen stammen („FuPa“ oder „Wikipedia“) – optional für ältere gespeicherte Daten
    var scorerQuelle: String?
    var abgerufen: Date = .now

    var istLeer: Bool {
        [gegruendet, mannschaften, verband, aktuellerMeister, rekordmeister, rekordspieler, rekordtorschuetze].allSatisfy { $0 == nil }
            && aufsteiger.isEmpty && vonOben.isEmpty && torschuetzen.isEmpty && vorlagen.isEmpty
    }
}

/// Lädt die Fakten einer Liga aus der Wikipedia und merkt sie sich (12 Stunden)
@Observable
final class FaktenDienst {
    static let shared = FaktenDienst()

    private(set) var fakten: [String: LigaFakten] = [:]
    private(set) var laedt: Set<String> = []

    private init() {}

    /// Nach dem Import des GitHub-Datenpakets: gemerkte Fakten verwerfen, sie werden aus den neuen Dateien gelesen
    func speicherLeeren() {
        fakten.removeAll()
    }

    /// `nurOhneDaten`: beim Öffnen einer Seite – nur laden, wenn noch nichts gespeichert ist.
    /// Im Datenabgleich einmal am Tag (Torjäger ändern sich nach jedem Spieltag)
    func laden(_ liga: Liga, erzwingen: Bool = false, nurOhneDaten: Bool = false) async {
        // GitHub-Import aktiv: Fakten kommen aus dem Datenpaket
        if Datenpaket.aktiv {
            if fakten[liga.id] == nil { fakten[liga.id] = Self.ausDatei(liga.id) }
            return
        }
        // Beim Aktualisieren per Hand nicht die gemerkte Seite nehmen
        if erzwingen { await WikipediaSpeicher.shared.leeren() }
        if !erzwingen, let vorhanden = fakten[liga.id] ?? Self.ausDatei(liga.id) {
            fakten[liga.id] = vorhanden
            let frisch = Date.now.timeIntervalSince(vorhanden.abgerufen) < 20 * 60 * 60
            // Alte Speicherstände ohne Torjäger (z. B. von vor den FuPa-Torjägern) gelten als „noch keine Daten“
            let unvollstaendig = vorhanden.torschuetzen.isEmpty && (liga.landCode == "DE" || vorhanden.istLeer)
            if frisch || (nurOhneDaten && !unvollstaendig) { return }
        }
        guard !laedt.contains(liga.id), let (quelle, staffel) = TabellenDienst.quelle(fuer: liga) else { return }
        laedt.insert(liga.id)
        defer { laedt.remove(liga.id) }

        var ergebnis = LigaFakten()
        // Hauptartikel der Liga: Titelmuster ohne Saison („Fußball-Bundesliga {saison}“ → „Fußball-Bundesliga“)
        let hauptartikel = quelle.titelMuster
            .replacingOccurrences(of: "{saison}", with: "")
            .replacingOccurrences(of: "Template:", with: "")
            .replacingOccurrences(of: "season table", with: "")
            .trimmingCharacters(in: .whitespaces)
        // Wo der Name aus dem Titelmuster auf einen anderen Artikel führt (z. B. „Liga de Ascenso“ = Honduras)
        let ueberschrieben: [String: String] = ["CL|Liga de Ascenso": "Primera B de Chile", "PY|Copa de Primera": "Paraguayan Primera División"]
        // Auswerten jeweils im Hintergrund – die Seiten sind groß
        let wiki = quelle.wiki
        if let text = await LigenAktualisierung.ladeSeite(wiki: wiki, titel: ueberschrieben[liga.id] ?? hauptartikel) {
            ergebnis = await Hintergrund.ausfuehren { [ergebnis] in
                var f = ergebnis
                FaktenDienst.steckbrief(text, wiki: wiki, in: &f)
                return f
            }
        }
        // Saisonartikel: Neulinge und Torjäger
        if let text = await LigenAktualisierung.ladeSeite(wiki: wiki, titel: quelle.titel(fuer: .aktuell)) {
            ergebnis = await Hintergrund.ausfuehren { [ergebnis] in
                var f = ergebnis
                let bereich = staffel.flatMap { FaktenDienst.abschnitt(text, ueberschrift: "Staffel " + $0) } ?? text
                if wiki == "de" { FaktenDienst.neulinge(text, in: &f) }
                f.torschuetzen = FaktenDienst.scorerListe(bereich, ueberschrift: wiki == "de" ? "Torschützenliste" : "Top goalscorers")
                f.vorlagen = FaktenDienst.scorerListe(bereich, ueberschrift: wiki == "de" ? "Torvorlagenliste" : "Top assists")
                return f
            }
        }
        if !ergebnis.torschuetzen.isEmpty { ergebnis.scorerQuelle = "Wikipedia" }
        // Deutsche Ligen: Torjäger und Vorlagen von FuPa – aktueller und vollständiger als Wikipedia
        Quellenwaechter.ergebnis("wikipediaFakten", erfolg: !ergebnis.istLeer)
        if liga.landCode == "DE" {
            let liste = await FuPa.torjaeger(ligaID: liga.id, kandidaten: liga.vereine) ?? []
            Quellenwaechter.ergebnis("fupaTorjaeger", erfolg: !liste.isEmpty)
            guard !liste.isEmpty else { return speichern(ergebnis, id: liga.id) }
            ergebnis.torschuetzen = Self.rangliste(liste.map { ($0.name, $0.verein, $0.tore) })
            ergebnis.vorlagen = Self.rangliste(liste.filter { $0.vorlagen > 0 }.map { ($0.name, $0.verein, $0.vorlagen) })
            ergebnis.scorerQuelle = "FuPa"
        }
        speichern(ergebnis, id: liga.id)
    }

    /// Neue Fakten übernehmen – aber nie gute alte Daten durch leere ersetzen (Quelle gestört oder Format geändert).
    /// Fehlende Teile (z. B. nur die Torjäger) werden aus dem alten Stand ergänzt.
    private func speichern(_ neu: LigaFakten, id: String) {
        var ergebnis = neu
        if let alt = fakten[id] ?? Self.ausDatei(id) {
            if ergebnis.istLeer && !alt.istLeer {
                // Alles leer: alten Stand behalten (das Datum bleibt alt, damit es beim nächsten Mal erneut versucht wird)
                fakten[id] = alt
                return
            }
            if ergebnis.torschuetzen.isEmpty && !alt.torschuetzen.isEmpty {
                ergebnis.torschuetzen = alt.torschuetzen
                ergebnis.vorlagen = alt.vorlagen
                ergebnis.scorerQuelle = alt.scorerQuelle
            }
        }
        ergebnis.abgerufen = .now
        fakten[id] = ergebnis
        Self.inDatei(ergebnis, id)
    }

    /// Fakten eines Pokals: Steckbrief aus dem Hauptartikel, Torjäger aus dem Saisonartikel
    func laden(pokal: Pokal, erzwingen: Bool = false, nurOhneDaten: Bool = false) async {
        if Datenpaket.aktiv {
            if fakten[pokal.id] == nil { fakten[pokal.id] = Self.ausDatei(pokal.id) }
            return
        }
        if erzwingen { await WikipediaSpeicher.shared.leeren() }
        if !erzwingen, let vorhanden = fakten[pokal.id] ?? Self.ausDatei(pokal.id) {
            fakten[pokal.id] = vorhanden
            if nurOhneDaten || Date.now.timeIntervalSince(vorhanden.abgerufen) < 20 * 60 * 60 { return }
        }
        guard !laedt.contains(pokal.id), let haupt = pokal.faktenArtikel else { return }
        laedt.insert(pokal.id)
        defer { laedt.remove(pokal.id) }

        var ergebnis = LigaFakten()
        let hauptWiki = haupt.wiki
        if let text = await LigenAktualisierung.ladeSeite(wiki: hauptWiki, titel: haupt.titel) {
            ergebnis = await Hintergrund.ausfuehren { [ergebnis] in
                var f = ergebnis
                FaktenDienst.steckbrief(text, wiki: hauptWiki, in: &f)
                return f
            }
        }
        if let saison = pokal.saisonArtikel,
           let text = await LigenAktualisierung.ladeSeite(wiki: saison.wiki, titel: saison.titel) {
            let deutsch = saison.wiki == "de"
            ergebnis.torschuetzen = await Hintergrund.ausfuehren {
                let liste = FaktenDienst.scorerListe(text, ueberschrift: deutsch ? "Beste Torschützen" : "Top goalscorers")
                return liste.isEmpty && deutsch ? FaktenDienst.scorerListe(text, ueberschrift: "Torschützenliste") : liste
            }
        }
        // Turniere (WM, EM, Nations League): Torjäger aus dem Wikipedia-Datenmodul
        if ergebnis.torschuetzen.isEmpty, let modul = pokal.torjaegerModul,
           let text = await LigenAktualisierung.ladeSeite(wiki: "en", titel: modul.titel) {
            ergebnis.torschuetzen = await Hintergrund.ausfuehren { FaktenDienst.torjaegerAusModul(text, nurGruppe: modul.gruppe) }
        }
        if !ergebnis.torschuetzen.isEmpty { ergebnis.scorerQuelle = "Wikipedia" }
        Quellenwaechter.ergebnis("wikipediaFakten", erfolg: !ergebnis.istLeer)
        speichern(ergebnis, id: pokal.id)
    }

    /// Sortiert nach Wert; gleiche Werte teilen sich den Platz
    nonisolated private static func rangliste(_ eintraege: [(name: String, verein: String, wert: Int)]) -> [Scorer] {
        let sortiert = eintraege.sorted { ($0.wert, $1.name) > ($1.wert, $0.name) }
        var ergebnis: [Scorer] = []
        for (i, e) in sortiert.enumerated() {
            let rang = i > 0 && sortiert[i - 1].wert == e.wert ? ergebnis[i - 1].rang : i + 1
            ergebnis.append(Scorer(rang: rang, name: e.name, verein: e.verein, wert: e.wert))
        }
        return ergebnis
    }

    /// „Spain (4 titles)“ → „Spanien (4 Titel)“, „Portugal (2nd title)“ → „Portugal (2. Titel)“
    nonisolated static func titelAnzahlDeutsch(_ text: String) -> String {
        guard let klammer = text.range(of: " (") else { return Nationalteams.vereinheitlicht(text) }
        let name = Nationalteams.vereinheitlicht(String(text[..<klammer.lowerBound]))
        var zusatz = String(text[klammer.lowerBound...])
        if let n = LigenAktualisierung.treffer(#"(\d+)(?:st|nd|rd|th) titles?"#, in: zusatz).first?.first.flatMap(Int.init) {
            zusatz = " (" + String(localized: "\(n). Titel") + ")"
        } else if let n = LigenAktualisierung.treffer(#"(\d+) titles?"#, in: zusatz).first?.first.flatMap(Int.init) {
            zusatz = " (" + String(localized: "\(n) Titel") + ")"
        }
        return name + zusatz
    }

    /// Torjäger aus „Module:Goalscorers/data/…“: Einträge wie {"[[Lionel Messi]]", "ARG", 8 } (mehrere Zahlen = Runden, werden addiert).
    /// `nurGruppe`: Nations League – nur Länder dieser Liga (A–D) laut „data.groups“
    nonisolated static func torjaegerAusModul(_ text: String, nurGruppe: String?) -> [Scorer] {
        var erlaubt: Set<String>?
        // Nur im Block „data.groups“ suchen (weiter oben steht z. B. „B = { 48, "complete" }“ für den Stand)
        let gruppenBlock = text.range(of: "data.groups").map { start in
            let rest = text[start.upperBound...]
            return String(rest[..<(rest.range(of: "\ndata.")?.lowerBound ?? rest.endIndex)])
        } ?? ""
        if let gruppe = nurGruppe,
           let liste = LigenAktualisierung.treffer(#"(?m)^\s*"# + gruppe + #"\s*=\s*\{([^}]*)\}"#, in: gruppenBlock).first?.first {
            erlaubt = Set(LigenAktualisierung.treffer(#""([A-Z]{3})""#, in: liste).compactMap(\.first))
        }
        var eintraege: [(name: String, verein: String, wert: Int)] = []
        for teile in LigenAktualisierung.treffer(#"\{\s*"([^"]+)"\s*,\s*"([A-Z]{3})"\s*,\s*([\d,\s]+)\}"#, in: text) {
            guard teile.count == 3 else { continue }
            if let erlaubt, !erlaubt.contains(teile[1]) { continue }
            let tore = teile[2].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.reduce(0, +)
            guard tore > 0 else { continue }
            let name = bereinigt(teile[0].replacingOccurrences(of: "&nbsp;", with: " "))
            eintraege.append((name, Nationalteams.name(teile[1]) ?? teile[1], tore))
        }
        return Array(rangliste(eintraege).prefix(15))
    }

    // MARK: - Steckbrief (Infobox)

    nonisolated private static func steckbrief(_ text: String, wiki: String, in f: inout LigaFakten) {
        func feld(_ namen: [String]) -> String? {
            for name in namen {
                // Nur bis zum Zeilenende – leere Felder sollen nicht die nächste Zeile erwischen
                if let wert = LigenAktualisierung.treffer(#"(?im)^[ \t]*\|[ \t]*"# + NSRegularExpression.escapedPattern(for: name) + #"[ \t]*=[ \t]*([^\n]*)$"#, in: text).first?.first {
                    // Nationalmannschaften als Kürzel ({{fb|ESP}}) → Ländername, sonst gingen sie beim Bereinigen verloren
                    let ohneNowrap = Nationalteams.vorlagenErsetzen(wert)
                        .replacingOccurrences(of: #"\{\{\s*[Nn]owrap\s*\|([^{}]*)\}\}"#, with: "$1", options: .regularExpression)
                    let rein = bereinigt(ohneNowrap)
                    if !rein.isEmpty { return rein }
                }
            }
            return nil
        }
        if wiki == "de" {
            // Pokale: „Erstaustragung“, „Titelträger“, „Rekordsieger“
            f.gegruendet = feld(["Gegründet", "Erstaustragung"])
            f.mannschaften = feld(["Mannschaften"])
            f.verband = feld(["Verband"])
            f.aktuellerMeister = feld(["Aktueller Meister", "Titelträger"])
            f.rekordmeister = feld(["Rekordmeister", "Rekordsieger"])
            f.rekordspieler = feld(["Rekordspieler"])
            f.rekordtorschuetze = feld(["Rekordtorschütze"])
        } else {
            f.gegruendet = feld(["founded"])
            f.mannschaften = feld(["teams", "number of teams", "number_of_teams"]).map { wert in
                // Mehrere Angaben über die Jahre („13 (1930), …, 48 (2026–present)“) → nur die aktuelle Zahl
                let letzte = wert.components(separatedBy: ", ").last ?? wert
                return letzte.replacingOccurrences(of: #"\s*\([^)]*present\)"#, with: "", options: .regularExpression)
            }
            f.verband = feld(["confed", "organiser", "organizer", "region"])
            f.aktuellerMeister = feld(["champions", "current champions", "current_champions"]).map(titelAnzahlDeutsch)
            f.rekordmeister = feld(["most_champs", "most successful club", "most_successful_club", "most successful team", "most_successful_team"])
                .map(titelAnzahlDeutsch)
            f.rekordspieler = feld(["most_appearances", "most appearances"])
            f.rekordtorschuetze = feld(["top_goalscorer", "top scorer"])
        }
    }

    /// Wiki-Text lesbar machen: Links, Vorlagen, Fußnoten und Zeilenumbrüche entfernen
    nonisolated static func bereinigt(_ wert: String) -> String {
        var t = wert
        t = t.replacingOccurrences(of: #"<ref[^>]*/>|<ref[^>]*>.*?</ref>"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"<br\s*/?>"#, with: ", ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "&nbsp;", with: " ")
        // [[Ziel|Text]] → Text, [[Ziel]] → Ziel
        t = t.replacingOccurrences(of: #"\[\[(?:[^\]|]*\|)?([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
        // [https://… Text] → Text
        t = t.replacingOccurrences(of: #"\[https?://[^\s\]]+\s*([^\]]*)\]"#, with: "$1", options: .regularExpression)
        // Reine Flaggen ohne Namen entfernen: „{{ENG|#}} [[Aston Villa]]“ → „Aston Villa“
        t = t.replacingOccurrences(of: #"\{\{[A-Z]{2,3}\|#\}\}\s*"#, with: "", options: .regularExpression)
        // Flagge mit Ziel und Anzeigetext: {{COL|Luis Suárez (Fußballspieler, 1997)|Luis Suárez}} → Luis Suárez
        t = t.replacingOccurrences(of: #"\{\{[A-Z]{2,3}\|[^{}|=]+\|([^{}|=]+)\}\}"#, with: "$1", options: .regularExpression)
        // Jahreszahl aus {{Start date and age|df=yes|1871}} behalten
        t = t.replacingOccurrences(of: #"\{\{[Ss]tart date(?: and age)?\|(?:[a-z]+=[a-z]+\|)*(\d{4})[^{}]*\}\}"#, with: "$1", options: .regularExpression)
        // Flaggen-Vorlagen mit Namen behalten: {{DEU|Ziel=Willi Landgraf}} oder {{DEU|Simon Terodde}} → Name
        t = t.replacingOccurrences(of: #"\{\{[A-Z]{2,3}\|(?:Ziel=)?([^{}|=]+)(?:\|[^{}]*)?\}\}"#, with: "$1", options: .regularExpression)
        // {{Vorlage|…}} entfernen (mehrfach für verschachtelte)
        for _ in 0..<3 { t = t.replacingOccurrences(of: #"\{\{[^{}]*\}\}"#, with: "", options: .regularExpression) }
        t = t.replacingOccurrences(of: "'''", with: "").replacingOccurrences(of: "''", with: "")
        t = t.replacingOccurrences(of: #"\s*,\s*(,\s*)+"#, with: ", ", options: .regularExpression)
        // „Bundesliga:, FC Bayern“ → „Bundesliga: FC Bayern“, „Amateure ,  (6 Titel)“ → „Amateure (6 Titel)“
        t = t.replacingOccurrences(of: #":\s*,\s*"#, with: ": ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s*,\s*\("#, with: " (", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " ,:\n"))
    }

    // MARK: - Neulinge (Teilnehmer-Abschnitt)

    /// „* die Aufsteiger aus …:“ und „* der Absteiger aus …:“, darunter „** [[Verein]]“
    nonisolated private static func neulinge(_ text: String, in f: inout LigaFakten) {
        guard let bereich = abschnitt(text, ueberschrift: "Teilnehmer") else { return }
        var gruppe: Int? = nil   // 1 = Aufsteiger, 2 = von oben
        for zeile in bereich.components(separatedBy: "\n") {
            if zeile.hasPrefix("* ") || zeile.hasPrefix("*[") {
                let klein = zeile.lowercased()
                gruppe = klein.contains("aufsteiger") ? 1 : (klein.contains("absteiger") ? 2 : nil)
            } else if zeile.hasPrefix("**"), let gruppe {
                // Letzter Link der Zeile ist der Verein (davor steht oft ein Wappen-Bild)
                let links = LigenAktualisierung.treffer(#"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: zeile)
                    .filter { !$0[0].hasPrefix("Datei:") && !$0[0].hasPrefix("File:") }
                guard let link = links.last else { continue }
                let name = link.count > 1 && !link[1].isEmpty ? link[1] : link[0]
                if gruppe == 1 { f.aufsteiger.append(name) } else { f.vonOben.append(name) }
            }
        }
    }

    // MARK: - Torschützen und Vorlagen

    /// Liest eine Tabelle „Pl. | Spieler | Mannschaft | Tore“ (auch mit zusammengefassten Zeilen bei gleichem Platz)
    nonisolated private static func scorerListe(_ text: String, ueberschrift: String) -> [Scorer] {
        guard let bereich = abschnitt(text, ueberschrift: ueberschrift),
              let anfang = bereich.range(of: "{|"),
              let ende = bereich[anfang.upperBound...].range(of: "\n|}") else { return [] }
        let tabelle = bereich[anfang.lowerBound..<ende.lowerBound]
        var liste: [Scorer] = []
        var rang = 0
        var uebertrag: (wert: Int, rest: Int)?
        for zeile in tabelle.components(separatedBy: "\n|-").dropFirst() {
            var zellen: [String] = []
            for teil in zeile.split(separator: "\n") {
                guard teil.hasPrefix("|") || teil.hasPrefix("!") else { continue }
                if teil.hasPrefix("!") && teil.contains("!!") { zellen = []; break }   // Kopfzeile
                // Platz steht in einer eigenen „!“-Zelle
                if teil.hasPrefix("!") {
                    if let zahl = LigenAktualisierung.treffer(#"(\d+)\.?\s*$"#, in: String(teil)).first?.first, let r = Int(zahl) { rang = r }
                    continue
                }
                for roh in teil.dropFirst().components(separatedBy: "||") { zellen.append(String(roh)) }
            }
            // Englische Listen: Platz in einer normalen Zelle („|align="center" rowspan="14"| 2“)
            if zellen.count >= 4, let r = Int(bereinigt(ohneAttribute(zellen[0]))) {
                rang = r
                zellen.removeFirst()
            }
            guard zellen.count >= 2 else { continue }
            let spieler = spielername(zellen[0])
            let verein = bereinigt(ohneAttribute(zellen[1]))
            var wert: Int?
            if zellen.count >= 3 {
                let zelle = zellen[zellen.count - 1]
                wert = Int(bereinigt(ohneAttribute(zelle)).filter(\.isNumber))
                if let anzahl = LigenAktualisierung.treffer(#"rowspan\s*=\s*"?(\d+)"#, in: zelle).first?.first, let n = Int(anzahl), let wert {
                    uebertrag = (wert, n - 1)
                }
            } else if let u = uebertrag, u.rest > 0 {
                wert = u.wert
                uebertrag = (u.wert, u.rest - 1)
            }
            guard !spieler.isEmpty, let wert else { continue }
            liste.append(Scorer(rang: max(rang, 1), name: spieler, verein: verein, wert: wert))
            if liste.count >= 15 { break }
        }
        return liste
    }

    /// „{{DEU|Ziel=Niclas Füllkrug}}“, „{{DEU|#}} Timur Kesim“ oder „[[Name]]“ → Name
    nonisolated private static func spielername(_ zelle: String) -> String {
        if let ziel = LigenAktualisierung.treffer(#"Ziel\s*=\s*([^}|]+)"#, in: zelle).first?.first {
            return ziel.trimmingCharacters(in: .whitespaces)
        }
        return bereinigt(ohneAttribute(zelle))
    }

    nonisolated private static func ohneAttribute(_ zelle: String) -> String {
        if let strich = zelle.firstIndex(of: "|") {
            let vorne = zelle[..<strich]
            if vorne.contains("="), !vorne.contains("[["), !vorne.contains("{{") { return String(zelle[zelle.index(after: strich)...]) }
        }
        return zelle
    }

    /// Text eines Abschnitts (bis zur nächsten Überschrift gleicher oder höherer Ebene)
    nonisolated static func abschnitt(_ text: String, ueberschrift: String) -> String? {
        guard let kopf = text.range(of: #"\n(=+)\s*"# + NSRegularExpression.escapedPattern(for: ueberschrift) + #"\s*=+"#, options: .regularExpression) else { return nil }
        let ebene = text[kopf].filter { $0 == "=" }.count / 2
        let rest = text[kopf.upperBound...]
        let muster = #"\n={1,"# + String(ebene) + #"}[^=]"#
        let ende = rest.range(of: muster, options: .regularExpression)?.lowerBound ?? rest.endIndex
        return String(rest[..<ende])
    }

    // MARK: - Speichern

    private static func dateiURL(_ id: String) -> URL {
        URL.cachesDirectory.appending(path: "Fakten").appending(path: id.replacingOccurrences(of: "|", with: "_").replacingOccurrences(of: "/", with: "-") + ".json")
    }

    private static func ausDatei(_ id: String) -> LigaFakten? {
        guard let daten = try? Data(contentsOf: dateiURL(id)),
              var fakten = try? JSONDecoder().decode(LigaFakten.self, from: daten) else { return nil }
        // Nationalmannschaften in der Sprache des iPhones (das Datenpaket hat englische Ländernamen)
        guard id.hasPrefix("INT|") else { return fakten }
        fakten.aktuellerMeister = fakten.aktuellerMeister.map(titelAnzahlDeutsch)
        fakten.rekordmeister = fakten.rekordmeister.map(titelAnzahlDeutsch)
        let land = { (s: Scorer) in Scorer(rang: s.rang, name: s.name, verein: Nationalteams.vereinheitlicht(s.verein), wert: s.wert) }
        fakten.torschuetzen = fakten.torschuetzen.map(land)
        fakten.vorlagen = fakten.vorlagen.map(land)
        return fakten
    }

    private static func inDatei(_ f: LigaFakten, _ id: String) {
        let url = dateiURL(id)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let daten = try? JSONEncoder().encode(f) { try? daten.write(to: url, options: .atomic) }
    }
}
