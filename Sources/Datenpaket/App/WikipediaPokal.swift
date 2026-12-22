import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Nationale Pokale aus der englischen Wikipedia (Phase 3): Saisonseiten wie „2026–27 FA Cup“.
/// Fast alle nutzen die Vorlage {{Football box collapsible}} mit Datum, Uhrzeit, Teams, Ergebnis und Stadion;
/// die Runde steht als Überschrift darüber („== Third round ==“).
/// `nonisolated`: Die Auswertung der (großen) Seiten läuft nicht auf dem Bildschirm-Thread – sonst ruckelt die App.
nonisolated enum WikipediaPokal {

    /// Seitentitel der laufenden Saison, z. B. „2026–27 FA Cup“ (Gedankenstrich wie auf Wikipedia)
    static func titel(_ muster: String) -> String {
        let jahr = Saison.aktuell.startJahr
        let saison = "\(jahr)–\(String(jahr + 1).suffix(2))"
        // Pokale im Kalenderjahr (Norwegen, Brasilien …): das laufende Jahr
        let kalenderjahr = String(Calendar.current.component(.year, from: .now))
        // „{jahr2}“: zweites Jahr der Saison (z. B. Nations League Finals 2027 in der Saison 2026/27)
        return muster.replacingOccurrences(of: "{saison}", with: saison).replacingOccurrences(of: "{jahr}", with: kalenderjahr)
            .replacingOccurrences(of: "{jahr2}", with: String(jahr + 1))
    }

    /// Alle Spiele des Pokals (Laden auf dem Haupt-Thread, Auswerten im Hintergrund)
    @MainActor
    static func spiele(pokal: Pokal, muster: String) async -> [Spiel] {
        // Manche Wettbewerbe verteilen sich auf mehrere Seiten (Gruppenphase, K.-o.-Phase)
        var spiele: [Spiel] = []
        for seite in [muster] + pokal.weitereSeiten {
            guard let text = await LigenAktualisierung.ladeSeite(wiki: "en", titel: titel(seite)) else { continue }
            let neu = await auswerten(text, pokal: pokal, kandidaten: kandidaten(fuer: pokal))
            spiele += neu.filter { s in !spiele.contains { $0.id == s.id } }
        }
        // Nations League: Die Play-off-Seite enthält A/B und B/C – jede Liga behält nur ihre eigenen Play-offs
        if pokal.istNationsLeague, let liga = pokal.id.last.map(String.init) {
            spiele = spiele.filter { spiel in
                guard let runde = spiel.runde, runde.hasPrefix(String(localized: "Play-offs Liga")) else { return true }
                return runde.contains(liga + "/") || runde.contains("/" + liga)
            }
        }
        return spiele
    }

    /// Vereine, auf die die Namen abgeglichen werden – bei Nationalmannschaften keine (die Namen kommen aus den Länderkürzeln)
    @MainActor
    private static func kandidaten(fuer pokal: Pokal) -> [Verein] {
        if pokal.istNationalteams { return [] }
        return Vereinsverzeichnis.alle.filter { $0.land == pokal.landCode }
    }

    /// Liest alle Spiele aus dem Seitentext – läuft im Hintergrund (`@concurrent`)
    @concurrent
    static func auswerten(_ text: String, pokal: Pokal, kandidaten: [Verein], standardRunde: String? = nil) async -> [Spiel] {
        let zeitzone = TimeZone(identifier: zeitzone(pokal.landCode)) ?? .current

        var spiele: [Spiel] = []
        // Überschriften als Stapel (Ebene, Text) – die Runde ergibt sich aus allen Ebenen,
        // z. B. „League phase“ › „Matchday 2“ → „Ligaphase – 2. Spieltag“
        var stapel: [(ebene: Int, text: String)] = []
        var runde: String?
        var nummern: [String: Int] = [:]
        var abschnittsText = ""
        // Datumszeile über Tabellenspielen: „!colspan="3" …|10 February 2027“
        var tabellenDatum: Date?
        var index = text.startIndex
        let kalenderjahr = pokal.wikiMuster?.contains("{jahr}") ?? false

        func nummer(_ name: String) -> Int {
            if let n = nummern[name] { return n }
            nummern[name] = nummern.count + 1
            return nummern.count
        }

        // Text der Reihe nach durchgehen: Überschriften, Datumszeilen und Spiele (zwei Vorlagen)
        let muster = #"(?m)^(==+)\s*([^=\n]+?)\s*==+\s*$|\{\{\s*(?:#invoke:\s*)?[Ff]ootball ?box(?: collapsible)?\s*(?:\|\s*main)?\s*(?:\n|\|)|\{\{\s*OneLegResult\s*\||(?m)^!.*\|\s*(\d{1,2} [A-Z][a-z]+ \d{4})\s*$"#
        while let treffer = text.range(of: muster, options: .regularExpression, range: index..<text.endIndex) {
            let stueck = String(text[treffer])
            if stueck.hasPrefix("=") {
                let ebene = stueck.prefix { $0 == "=" }.count
                let name = stueck.trimmingCharacters(in: CharacterSet(charactersIn: "= \n"))
                // Allgemeine Überschriften („Matches“, „Summary“) gehören immer zur Runde davor –
                // auch wenn sie auf Wikipedia versehentlich auf derselben Ebene stehen
                let allgemein = Self.istAllgemein(name)
                stapel.removeAll { allgemein ? ($0.ebene > ebene || ($0.ebene == ebene && Self.istAllgemein($0.text))) : $0.ebene >= ebene }
                stapel.append((ebene, name))
                runde = rundenName(stapel.map(\.text))
                tabellenDatum = nil
                // Einleitungstext des Abschnitts (für Spiele ohne eigenes Datum)
                let rest = text[treffer.upperBound...]
                let naechste = rest.range(of: #"\n=="#, options: .regularExpression)?.lowerBound ?? rest.endIndex
                abschnittsText = String(rest[..<naechste].prefix(1500))
                index = treffer.upperBound
                continue
            }
            if stueck.hasPrefix("!") {
                tabellenDatum = datum(String(stueck.split(separator: "|").last ?? ""), kalenderjahr: kalenderjahr)
                index = treffer.upperBound
                continue
            }
            let ende = blockEnde(text, ab: treffer.lowerBound)
            let block = String(text[treffer.lowerBound..<ende])
            index = ende
            // Seiten ohne Runden-Überschrift (z. B. „2026 FIFA World Cup Group A“): feste Runde der Seite
            guard let runde = runde ?? standardRunde else { continue }
            let spiel = stueck.contains("OneLeg")
                ? tabellenSpiel(aus: block, pokal: pokal, runde: runde, nummer: nummer(runde), kandidaten: kandidaten, zeitzone: zeitzone,
                                datum: tabellenDatum ?? gespieltAm(abschnittsText, kalenderjahr: kalenderjahr))
                : spiel(aus: block, pokal: pokal, runde: runde, nummer: nummer(runde), kandidaten: kandidaten, zeitzone: zeitzone)
            if let spiel { spiele.append(spiel) }
        }
        return spiele
    }

    private static func istAllgemein(_ name: String) -> Bool {
        ["matches", "summary", "results", "fixtures", "games"].contains(name.lowercased())
    }

    /// Rundenname aus allen Überschriften-Ebenen, z. B.
    /// [„League phase“, „Matches“, „Matchday 1“] → „Ligaphase – 1. Spieltag“,
    /// [„Regional stage“, „Finals“] → „Regionalphase – Finale“, [„Group stage“, „Group A“] → „Gruppenphase“
    static func rundenName(_ ueberschriften: [String]) -> String? {
        var phase: String?
        var qualifikation = false
        var innen: String?
        for (i, name) in ueberschriften.enumerated() {
            let n = name.lowercased()
            let istLetzte = i == ueberschriften.count - 1
            if n.contains("league phase") || n.contains("league stage") {
                phase = String(localized: "Ligaphase"); innen = nil
            } else if n.contains("group stage") || n.contains("group phase") {
                phase = String(localized: "Gruppenphase"); innen = nil
            } else if n.contains("regional stage") {
                phase = String(localized: "Regionalphase"); innen = nil
            } else if let gruppe = LigenAktualisierung.treffer(#"^group\s+([a-z]?\d{0,2})$"#, in: n).first?.first, !gruppe.isEmpty {
                // „Group A“, „Group 1“, „Group B1“ – Gruppen bei Turnieren und Kontinental-Pokalen
                innen = String(localized: "Gruppe \(gruppe.uppercased())")
            } else if let tag = LigenAktualisierung.treffer(#"matchday\s*(\d+)"#, in: n).first?.first {
                innen = String(localized: "\(tag). Spieltag")
            } else if istRunde(name) {
                // Übergeordnete Qualifikations-Abschnitte („Qualifying rounds“) nur merken
                if !istLetzte, ["qualifying", "qualification", "preliminary"].contains(where: n.contains),
                   ueberschriften[(i + 1)...].contains(where: istRunde) {
                    qualifikation = true
                    continue
                }
                innen = deutscheRunde(name)
            }
        }
        if let innen {
            if let phase { return "\(phase) – \(innen)" }
            if qualifikation, !innen.contains(String(localized: "Qualifikation")) {
                return String(localized: "Qualifikation") + " – " + innen
            }
            return innen
        }
        return phase
    }

    /// Ein Spiel aus der Tabellen-Vorlage {{OneLegResult|Team 1|Region|2–1|Team 2|Region|winner=1}}
    private static func tabellenSpiel(aus block: String, pokal: Pokal, runde: String, nummer: Int,
                                      kandidaten: [Verein], zeitzone: TimeZone, datum tag: Date?) -> Spiel? {
        let teile = positionsParameter(block)
        guard teile.count >= 4, let tag else { return nil }
        let heim = teamName(teile[0]), gast = teamName(teile[3])
        let ergebnis = teile[2]
        // Freilos („bye“) und Platzhalter weglassen
        let platzhalter = ["winner", "loser", "tbd", "tba", "bye"]
        guard !heim.isEmpty, !gast.isEmpty, !ergebnis.lowercased().contains("bye"),
              !platzhalter.contains(where: { heim.lowercased().hasPrefix($0) || gast.lowercased().hasPrefix($0) }) else { return nil }
        let tore = LigenAktualisierung.treffer(#"^\s*'*(\d+)\s*[–\-]\s*(\d+)"#, in: FaktenDienst.bereinigt(ergebnis)).first
        var kalender = Calendar(identifier: .gregorian)
        kalender.timeZone = zeitzone
        var komponenten = kalender.dateComponents([.year, .month, .day], from: tag)
        // Noch offen: im Ergebnisfeld steht oft die Anstoßzeit („17:00“)
        if tore == nil, let zeit = LigenAktualisierung.treffer(#"(\d{1,2})[:.](\d{2})"#, in: ergebnis).first {
            komponenten.hour = Int(zeit[0]); komponenten.minute = Int(zeit[1])
        } else {
            komponenten.hour = 15
        }
        guard let anstoss = kalender.date(from: komponenten) else { return nil }
        let toreHeim = tore.flatMap { Int($0[0]) }, toreGast = tore.flatMap { Int($0[1]) }
        return Spiel(id: "wp-\(pokal.id)-\(heim)-\(gast)-\(Int(anstoss.timeIntervalSince1970))", ligaID: pokal.id, ligaName: pokal.name,
                     anstoss: anstoss, heim: NamensAbgleich.verein(fuer: heim, aus: kandidaten)?.name ?? heim,
                     gast: NamensAbgleich.verein(fuer: gast, aus: kandidaten)?.name ?? gast,
                     toreHeim: toreHeim, toreGast: toreGast, beendet: toreHeim != nil && toreGast != nil,
                     spieltag: nummer, runde: runde, entscheidung: tore == nil ? nil : entscheidung(ergebnis))
    }

    /// Tabellen-Ergebnis „1–1 (a.e.t.)“ oder „1–1 (4–3 p)“ → „n. V.“ bzw. „i. E. 4:3“
    private static func entscheidung(_ ergebnis: String) -> String? {
        // Roh lesen: das Elfmeterschießen steht oft als Vorlage {{pen.}} da
        let klein = ergebnis.lowercased()
        if let t = LigenAktualisierung.treffer(#"\((\d+)\s*[–\-]\s*(\d+)\s*(?:p|pen|on pen)"#, in: klein).first,
           let h = Int(t[0]), let g = Int(t[1]) {
            return Spiel.entscheidungText(verlaengerung: true, elfmeter: (h, g))
        }
        return klein.contains("a.e.t") || klein.contains("aet") ? Spiel.entscheidungText(verlaengerung: true, elfmeter: nil) : nil
    }

    /// „The matches were played from 14 to 16 August 2026“ → 14. August 2026 (Spiele ohne eigenes Datum)
    private static func gespieltAm(_ text: String, kalenderjahr: Bool) -> Date? {
        let monate = "January|February|March|April|May|June|July|August|September|October|November|December"
        guard let t = LigenAktualisierung.treffer(#"(?i)played\D{0,25}?(\d{1,2})(?:\s*(?:to|–|-|and)\s*\d{1,2})?\s+("# + monate + #")\s+(\d{4})"#, in: text).first else { return nil }
        return datum("\(t[0]) \(t[1]) \(t[2])", kalenderjahr: kalenderjahr)
    }

    /// Parameter ohne Namen in ihrer Reihenfolge (für {{OneLegResult|…}})
    private static func positionsParameter(_ block: String) -> [String] {
        var inhalt = Substring(block)
        if inhalt.hasPrefix("{{") { inhalt = inhalt.dropFirst(2) }
        if inhalt.hasSuffix("}}") { inhalt = inhalt.dropLast(2) }
        var teile: [String] = []
        var aktuell = ""
        var tiefe = 0
        var vorher: Character = " "
        for zeichen in inhalt {
            if (zeichen == "[" && vorher == "[") || (zeichen == "{" && vorher == "{") { tiefe += 1 }
            if (zeichen == "]" && vorher == "]") || (zeichen == "}" && vorher == "}") { tiefe = max(0, tiefe - 1) }
            if zeichen == "|" && tiefe == 0 {
                teile.append(aktuell); aktuell = ""
            } else {
                aktuell.append(zeichen)
            }
            vorher = zeichen
        }
        teile.append(aktuell)
        // Erstes Teil ist der Vorlagenname, benannte Parameter („winner=1“) weglassen
        return teile.dropFirst().filter { !$0.contains("=") || $0.contains("[[") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Parameter einer Vorlage – egal ob jeder in einer eigenen Zeile steht oder alle in einer
    /// (getrennt wird nur an „|“ außerhalb von [[…]] und {{…}})
    private static func parameter(_ block: String) -> [String: String] {
        var inhalt = Substring(block)
        // Äußere {{ und }} entfernen
        if inhalt.hasPrefix("{{") { inhalt = inhalt.dropFirst(2) }
        if inhalt.hasSuffix("}}") { inhalt = inhalt.dropLast(2) }
        var teile: [String] = []
        var aktuell = ""
        var tiefe = 0
        var vorher: Character = " "
        for zeichen in inhalt {
            if (zeichen == "[" && vorher == "[") || (zeichen == "{" && vorher == "{") { tiefe += 1 }
            if (zeichen == "]" && vorher == "]") || (zeichen == "}" && vorher == "}") { tiefe = max(0, tiefe - 1) }
            if zeichen == "|" && tiefe == 0 {
                teile.append(aktuell); aktuell = ""
            } else {
                aktuell.append(zeichen)
            }
            vorher = zeichen
        }
        teile.append(aktuell)
        var werte: [String: String] = [:]
        for teil in teile {
            guard let gleich = teil.firstIndex(of: "=") else { continue }
            let name = teil[..<gleich].trimmingCharacters(in: .whitespacesAndNewlines)
            werte[name] = teil[teil.index(after: gleich)...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return werte
    }

    /// Englische Rundennamen auf Deutsch („Round of 16“ → „Achtelfinale“)
    private static func deutscheRunde(_ name: String) -> String {
        let n = name.lowercased()
        // Nations League: Auf-/Abstiegs-Play-offs („League A vs League B“)
        if let ligen = LigenAktualisierung.treffer(#"league\s+([a-d])\s+vs\.?\s+league\s+([a-d])"#, in: n).first, ligen.count == 2 {
            return String(localized: "Play-offs Liga \(ligen[0].uppercased())/\(ligen[1].uppercased())")
        }
        if n.contains("third place") || n.contains("third-place") || n.contains("bronze") { return String(localized: "Spiel um Platz 3") }
        if n.contains("semi") { return String(localized: "Halbfinale") }
        if n.contains("quarter") { return String(localized: "Viertelfinale") }
        if n.contains("round of 16") || n.contains("last 16") || n.contains("eighth-final") || n.contains("eighth final") { return String(localized: "Achtelfinale") }
        if n.contains("round of 32") || n.contains("last 32") { return String(localized: "Sechzehntelfinale") }
        if n.contains("round of 64") || n.contains("last 64") { return String(localized: "Runde der letzten 64") }
        if n.contains("round of 128") { return String(localized: "Runde der letzten 128") }
        if n == "final" || n == "finals" || n.hasPrefix("final ") { return String(localized: "Finale") }
        let zahlen = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9]
        let vorrunde = n.contains("preliminary") || n.contains("qualifying") || n.contains("qualification")
        if let (wort, zahl) = zahlen.first(where: { n.hasPrefix($0.key) }) {
            _ = wort
            return vorrunde ? String(localized: "\(zahl). Qualifikationsrunde") : String(localized: "\(zahl). Runde")
        }
        // „Preliminary round one“ → 1. Qualifikationsrunde
        let endung = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5]
        if let (_, zahl) = endung.first(where: { n.hasSuffix(" " + $0.key) }) {
            return vorrunde ? String(localized: "\(zahl). Qualifikationsrunde") : String(localized: "\(zahl). Runde")
        }
        if let zahl = LigenAktualisierung.treffer(#"round\s*(\d+)"#, in: n).first?.first.flatMap({ Int($0) }) {
            return vorrunde ? String(localized: "\(zahl). Qualifikationsrunde") : String(localized: "\(zahl). Runde")
        }
        if vorrunde { return String(localized: "Qualifikation") }
        if n.contains("play") { return String(localized: "Play-offs") }
        return name
    }

    private static func istRunde(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["round", "final", "bronze", "third place", "qualifying", "qualification", "play-off", "playoff", "preliminary", "last 16", "last 32", "semi", "quarter"].contains(where: n.contains)
            || LigenAktualisierung.treffer(#"league\s+[a-d]\s+vs\.?\s+league\s+[a-d]"#, in: n).first != nil
            && !["references", "bracket", "top scorers", "statistics", "notes", "standings", "dates", "schedule", "seeding", "draw"].contains(where: n.contains)
    }

    /// Ende eines Vorlagen-Blocks (geschweifte Klammern zählen – darin stehen weitere Vorlagen)
    private static func blockEnde(_ text: String, ab start: String.Index) -> String.Index {
        var tiefe = 0
        var i = start
        while i < text.endIndex {
            let naechster = text.index(after: i)
            if text[i] == "{", naechster < text.endIndex, text[naechster] == "{" {
                tiefe += 1; i = text.index(after: naechster); continue
            }
            if text[i] == "}", naechster < text.endIndex, text[naechster] == "}" {
                tiefe -= 1; i = text.index(after: naechster)
                if tiefe == 0 { return i }
                continue
            }
            i = naechster
        }
        return text.endIndex
    }

    private static func spiel(aus block: String, pokal: Pokal, runde: String, nummer: Int,
                              kandidaten: [Verein], zeitzone: TimeZone) -> Spiel? {
        let werte = parameter(block)
        func feld(_ name: String) -> String { werte[name] ?? "" }
        let heim = teamName(feld("team1")), gast = teamName(feld("team2"))
        // Platzhalter künftiger Runden („Winner of Match 41“) weglassen
        let platzhalter = ["winner", "loser", "sieger", "tbd", "tba", "runner-up", "runners-up", "group ", "best third", "third place", "play-off winner"]
        // Turnier-Platzhalter („A3“, „1B“, „3A/B/C“) ebenfalls
        func istPlatzhalter(_ team: String) -> Bool {
            platzhalter.contains { team.lowercased().hasPrefix($0) }
                || team.range(of: #"^(?:[A-L]\d|\d[A-L](?:/[A-L])*)$"#, options: .regularExpression) != nil
        }
        guard !heim.isEmpty, !gast.isEmpty, !istPlatzhalter(heim), !istPlatzhalter(gast),
              let tag = datum(feld("date"), kalenderjahr: pokal.wikiMuster?.contains("{jahr}") ?? false) else { return nil }
        // Uhrzeit „19:30 [[GMT]]“ – Ortszeit des Landes
        var kalender = Calendar(identifier: .gregorian)
        // Uhrzeit mit Zeitverschiebung direkt dahinter gilt zuerst: {{UTZ|19:00|-5}} oder „19:45 [[UTC+01:00|UTC+1]]“
        // (bei Europaspielen steht vorne die mitteleuropäische Zeit, die Ortszeit in Klammern)
        let mitVerschiebung = LigenAktualisierung.treffer(
            #"(?i)(\d{1,2})[:.](\d{2})\s*(?:\||\s*\[*\s*utc\s*)([+\-−–]?\d{1,2})(?:[:.](\d{2}))?"#, in: feld("time")).first
        var zeit = LigenAktualisierung.treffer(#"(\d{1,2})[:.](\d{2})"#, in: feld("time")).first
        kalender.timeZone = zeitzone
        if let mitVerschiebung, let stunden = Int(mitVerschiebung[2].replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")) {
            let minuten = Int(mitVerschiebung[3]) ?? 0
            if let zone = TimeZone(secondsFromGMT: stunden * 3600 + (stunden < 0 ? -minuten : minuten) * 60) {
                kalender.timeZone = zone
                zeit = [mitVerschiebung[0], mitVerschiebung[1]]
            }
        }
        var teile = kalender.dateComponents([.year, .month, .day], from: tag)
        if let zeit {
            teile.hour = Int(zeit[0]); teile.minute = Int(zeit[1])
        } else {
            teile.hour = 15
        }
        guard let anstoss = kalender.date(from: teile) else { return nil }
        // Ergebnis „2–0“, „1–1 (a.e.t.)“, „{{score link|…|2–1}}“ – „v“ oder leer = noch offen
        let tore = LigenAktualisierung.treffer(#"(\d+)\s*[–\-]\s*(\d+)"#, in: feld("score")).first
        let toreHeim = tore.flatMap { Int($0[0]) }, toreGast = tore.flatMap { Int($0[1]) }
        // Verlängerung: „aet = yes“ oder „(a.e.t.)“ im Ergebnis; Elfmeterschießen: Feld „penaltyscore“
        let nachVerlaengerung = !feld("aet").isEmpty || feld("score").lowercased().contains("a.e.t")
        let elfmeter = LigenAktualisierung.treffer(#"(\d+)\s*[–\-]\s*(\d+)"#, in: feld("penaltyscore")).first
            .flatMap { t in Int(t[0]).flatMap { h in Int(t[1]).map { (heim: h, gast: $0) } } }
        return Spiel(id: "wp-\(pokal.id)-\(heim)-\(gast)-\(Int(anstoss.timeIntervalSince1970))", ligaID: pokal.id, ligaName: pokal.name,
                     anstoss: anstoss, heim: NamensAbgleich.verein(fuer: heim, aus: kandidaten)?.name ?? heim,
                     gast: NamensAbgleich.verein(fuer: gast, aus: kandidaten)?.name ?? gast,
                     toreHeim: toreHeim, toreGast: toreGast, beendet: toreHeim != nil && toreGast != nil,
                     spieltag: nummer, runde: runde, ort: spielort(feld("stadium"), feld("location")),
                     entscheidung: tore == nil ? nil : Spiel.entscheidungText(verlaengerung: nachVerlaengerung || elfmeter != nil, elfmeter: elfmeter))
    }

    /// „Memorial Stadium, Bristol“ aus den Feldern stadium und location
    private static func spielort(_ stadion: String, _ ort: String) -> String? {
        let teile = [FaktenDienst.bereinigt(stadion), FaktenDienst.bereinigt(ort)].filter { !$0.isEmpty }
        return teile.isEmpty ? nil : teile.joined(separator: ", ")
    }

    /// „'''[[Bristol Rovers F.C.|Bristol Rovers]] (4)'''“ → „Bristol Rovers“
    private static func teamName(_ roh: String) -> String {
        // Nationalmannschaften: {{fb-rt|GER}} → „Deutschland“
        let roh = Nationalteams.vorlagenErsetzen(roh)
        let abkuerzung = roh.replacingOccurrences(of: #"\{\{\s*[Aa]bbr\s*\|([^|}]+)\|[^}]*\}\}"#, with: "$1", options: .regularExpression)
        var t = FaktenDienst.bereinigt(abkuerzung)
        t = t.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
        // Liga-Kennzeichen vorne: „(3) Ehime FC“, „(2L) Rukh Lviv“, „(AM) …“
        t = t.replacingOccurrences(of: #"^\s*\([^)]{1,6}\)\s*"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// „6 November 2026“, „November 6, 2026“ oder {{Start date|2026|11|6}} – auch ohne Jahr („10 May“):
    /// dann das Pokaljahr (Kalenderjahr) bzw. bei Saison-Pokalen Juli–Dezember das erste, sonst das zweite Saisonjahr
    private static func datum(_ roh: String, kalenderjahr: Bool = false) -> Date? {
        if let v = LigenAktualisierung.treffer(#"(?i)start date\|(\d{4})\|(\d{1,2})\|(\d{1,2})"#, in: roh).first,
           let j = Int(v[0]), let m = Int(v[1]), let t = Int(v[2]) {
            return Calendar(identifier: .gregorian).date(from: DateComponents(year: j, month: m, day: t, hour: 12))
        }
        let text = FaktenDienst.bereinigt(roh)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        let sauber = text.trimmingCharacters(in: .whitespaces)
        for muster in ["d MMMM yyyy", "MMMM d, yyyy", "d MMM yyyy"] {
            format.dateFormat = muster
            if let d = format.date(from: sauber) { return d }
        }
        // Ohne Jahr
        for muster in ["d MMMM", "MMMM d"] {
            format.dateFormat = muster
            guard let d = format.date(from: sauber) else { continue }
            var teile = Calendar(identifier: .gregorian).dateComponents([.month, .day], from: d)
            let start = Saison.aktuell.startJahr
            teile.year = kalenderjahr ? Calendar.current.component(.year, from: .now) : ((teile.month ?? 1) >= 7 ? start : start + 1)
            teile.hour = 12
            return Calendar(identifier: .gregorian).date(from: teile)
        }
        return nil
    }

    private static func zeitzone(_ land: String) -> String {
        switch land {
        case "GB-ENG", "GB-SCT": "Europe/London"
        case "IE": "Europe/Dublin"
        case "PT": "Europe/Lisbon"
        case "TR": "Europe/Istanbul"
        case "GR", "BG", "RO", "UA", "FI": "Europe/Athens"
        case "RU": "Europe/Moscow"
        case "US": "America/New_York"
        case "BR": "America/Sao_Paulo"
        case "AR": "America/Argentina/Buenos_Aires"
        case "CL": "America/Santiago"
        case "JP": "Asia/Tokyo"
        case "AU": "Australia/Sydney"
        default: "Europe/Berlin"
        }
    }
}
