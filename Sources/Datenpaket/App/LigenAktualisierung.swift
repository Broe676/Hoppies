import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// Aktualisiert die Ligazugehörigkeit aller Vereine aus den Saisonseiten der Wikipedia.
/// - Läuft automatisch höchstens einmal pro Woche (beim App-Start) oder auf Knopfdruck.
/// - Bekannte Vereine behalten ihre Infos (Stadion, Wappen …) und bekommen nur die neue Liga.
/// - Schlägt etwas fehl, bleiben die bisherigen Daten erhalten.
@Observable
final class LigenAktualisierung {
    static let shared = LigenAktualisierung()

    /// Läuft gerade eine Aktualisierung?
    private(set) var laeuft = false
    /// Fortschritt von 0 bis 1 (für die Anzeige in den Einstellungen)
    private(set) var fortschritt: Double = 0
    /// Ergebnis der letzten Aktualisierung, z. B. "888 Vereine in 50 Ligen aktualisiert"
    private(set) var letzteMeldung: String?

    /// Höchstens einmal pro Woche automatisch
    static let intervall: TimeInterval = 7 * 24 * 60 * 60
    private static let schluesselLetzterVersuch = "ligenLetzterVersuch"

    private init() {}

    /// Wann zuletzt versucht wurde zu aktualisieren (auch wenn es nicht geklappt hat)
    var letzterVersuch: Date? {
        UserDefaults.standard.object(forKey: Self.schluesselLetzterVersuch) as? Date
    }

    /// Beim App-Start aufrufen: aktualisiert nur, wenn der letzte Versuch über eine Woche her ist
    func automatischPruefen() async {
        guard !Datenpaket.aktiv else { return }   // Verzeichnis kommt mit dem GitHub-Datenpaket
        if let letzterVersuch, Date.now.timeIntervalSince(letzterVersuch) < Self.intervall {
            // Keine Ligen-Aktualisierung fällig – fehlende Stadien trotzdem ergänzen (jeder Verein nur einmal pro Saison)
            await StadionErgaenzung.fehlendeErgaenzen()
            return
        }
        await aktualisieren()
    }

    /// Lädt alle Ligen neu (auf Knopfdruck oder automatisch)
    func aktualisieren() async {
        // Wirklich neu laden, nicht aus dem Zwischenspeicher
        await WikipediaSpeicher.shared.leeren()
        guard !laeuft else { return }
        laeuft = true
        fortschritt = 0
        defer { laeuft = false }
        UserDefaults.standard.set(Date.now, forKey: Self.schluesselLetzterVersuch)

        let saison = Saison.aktuell
        let quellen = LigaQuelle.alle
        var seiten: [String: String] = [:]          // bereits geladene Seiten (Österreich steht 2× drin)
        var ergebnisse: [(LigaQuelle, [TabellenEintrag])] = []

        for (index, quelle) in quellen.enumerated() {
            let titel = quelle.titel(fuer: saison)
            let schluessel = quelle.wiki + ":" + titel
            if seiten[schluessel] == nil, let text = await Self.ladeSeite(wiki: quelle.wiki, titel: titel) {
                seiten[schluessel] = text
                // Kurze Pause, um Wikipedia nicht zu belasten
                try? await Task.sleep(for: .milliseconds(400))
            }
            if let text = seiten[schluessel] {
                let eintraege = quelle.wiki == "en"
                    ? Self.vereineAusEnglischerSeite(text)
                    : Self.vereineAusDeutscherSeite(text, abschnitt: quelle.abschnitt)
                // Plausibilität: Eine Liga hat mindestens 8 Vereine
                if eintraege.count >= 8 {
                    ergebnisse.append((quelle, eintraege))
                }
            }
            fortschritt = Double(index + 1) / Double(quellen.count)
        }

        // Klappt weniger als 70 % (z. B. kein Internet oder neue Saisonseiten fehlen noch): nichts ändern
        guard Double(ergebnisse.count) >= Double(quellen.count) * 0.7 else {
            letzteMeldung = String(localized: "Keine Aktualisierung möglich – die bisherigen Ligen bleiben erhalten. Prüfe die Internetverbindung.")
            return
        }

        let alt = VereinsDaten.shared.vereine
        let (neu, anzahlNeu) = Self.zusammenfuehren(alt: alt, ergebnisse: ergebnisse)
        VereinsDaten.shared.ersetzen(durch: neu, saison: saison.deutsch)

        let anzahlVereine = neu.filter(\.hatLiga).count
        var meldung = String(localized: "\(anzahlVereine) Vereine in \(ergebnisse.count) Ligen aktualisiert (Saison \(saison.deutsch)).")
        if anzahlNeu > 0 {
            meldung += " " + String(localized: "\(anzahlNeu) neue Vereine.")
        }
        let fehlend = quellen.count - ergebnisse.count
        if fehlend > 0 {
            meldung += " " + String(localized: "\(fehlend) Ligen unverändert.")
        }
        letzteMeldung = meldung

        // Aufsteiger und andere Vereine ohne Stadion: Heimstadion im Hintergrund suchen
        await StadionErgaenzung.fehlendeErgaenzen()
    }

    // MARK: - Laden

    /// Lädt den Rohtext einer Wikipedia-Seite (folgt einer Weiterleitung) – über den gemeinsamen Zwischenspeicher
    static func ladeSeite(wiki: String, titel: String, weiterleitungen: Int = 0) async -> String? {
        await WikipediaSpeicher.shared.text(wiki: wiki, titel: titel) {
            await ladeSeiteDirekt(wiki: wiki, titel: titel, weiterleitungen: weiterleitungen)
        }
    }

    /// Gibt es die Seite bei Wikipedia? nil = unbekannt (z. B. keine Internetverbindung)
    static func seiteVorhanden(wiki: String, titel: String) async -> Bool? {
        let adresse = Fernsteuerung.adresse(.wikipedia).replacingOccurrences(of: "{wiki}", with: wiki)
            .replacingOccurrences(of: "index.php", with: "api.php")
        var komponenten = URLComponents(string: adresse)
        komponenten?.queryItems = [URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "titles", value: titel),
                                   URLQueryItem(name: "redirects", value: "1"), URLQueryItem(name: "format", value: "json"),
                                   URLQueryItem(name: "formatversion", value: "2")]
        guard let url = komponenten?.url else { return nil }
        var anfrage = URLRequest(url: url, timeoutInterval: 20)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: daten) as? [String: Any],
              let seiten = (json["query"] as? [String: Any])?["pages"] as? [[String: Any]],
              let seite = seiten.first else { return nil }
        return seite["missing"] == nil
    }

    /// Titel desselben Artikels in einer anderen Sprache (Sprachlinks), z. B. „Ligue 2 2026/27“ → „2026–27 Ligue 2“
    static func titel(von titel: String, wiki: String, nach sprache: String) async -> String? {
        let adresse = Fernsteuerung.adresse(.wikipedia).replacingOccurrences(of: "{wiki}", with: wiki)
            .replacingOccurrences(of: "index.php", with: "api.php")
        var komponenten = URLComponents(string: adresse)
        komponenten?.queryItems = [URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "prop", value: "langlinks"),
                                   URLQueryItem(name: "titles", value: titel), URLQueryItem(name: "lllang", value: sprache),
                                   URLQueryItem(name: "redirects", value: "1"), URLQueryItem(name: "format", value: "json"),
                                   URLQueryItem(name: "formatversion", value: "2")]
        guard let url = komponenten?.url else { return nil }
        var anfrage = URLRequest(url: url, timeoutInterval: 20)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: daten) as? [String: Any],
              let seiten = (json["query"] as? [String: Any])?["pages"] as? [[String: Any]],
              let links = seiten.first?["langlinks"] as? [[String: Any]] else { return nil }
        return links.first?["title"] as? String
    }

    /// Ruft die Seite wirklich bei Wikipedia ab
    private static func ladeSeiteDirekt(wiki: String, titel: String, weiterleitungen: Int) async -> String? {
        var komponenten = URLComponents(string: Fernsteuerung.adresse(.wikipedia).replacingOccurrences(of: "{wiki}", with: wiki))
        komponenten?.queryItems = [URLQueryItem(name: "title", value: titel), URLQueryItem(name: "action", value: "raw")]
        guard let url = komponenten?.url else { return nil }

        var anfrage = URLRequest(url: url, timeoutInterval: 30)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: daten, encoding: .utf8) else { return nil }

        // Weiterleitung, z. B. "#WEITERLEITUNG [[Neuer Titel]]"
        let anfang = text.prefix(200).uppercased()
        if (anfang.hasPrefix("#WEITERLEITUNG") || anfang.hasPrefix("#REDIRECT")), weiterleitungen < 2,
           let ziel = treffer(#"\[\[([^\]|#]+)"#, in: text).first?.first {
            return await ladeSeite(wiki: wiki, titel: ziel, weiterleitungen: weiterleitungen + 1)
        }
        return text
    }

    // MARK: - Auslesen

    /// Ein Verein, wie er in einer Tabelle steht
    struct TabellenEintrag {
        let artikel: String
        let anzeige: String
        let staffel: String?
    }

    /// Deutsche Wikipedia: Zeilen der Vorlage "Fußballtabelle/Zeile" mit "Verein=[[…]]"
    static func vereineAusDeutscherSeite(_ text: String, abschnitt: String?) -> [TabellenEintrag] {
        var bereich = Substring(text)
        if let abschnitt {
            // Nur den gewünschten Abschnitt (bis zur nächsten Hauptüberschrift)
            guard let start = text.range(of: "\n== " + abschnitt) ?? text.range(of: "\n==" + abschnitt) else { return [] }
            let rest = text[start.upperBound...]
            let ende = rest.range(of: #"\n==[^=]"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
            bereich = rest[..<ende]
        }

        var staffel: String?
        var gesehen = Set<String>()
        var ergebnis: [TabellenEintrag] = []
        for zeile in bereich.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            if let name = treffer(#"^==\s*Staffel\s+(.*?)\s*==\s*$"#, in: zeile).first?.first {
                staffel = name
                continue
            }
            guard zeile.hasPrefix("{{Fußballtabelle/Zeile") else { continue }

            var artikel: String?
            var anzeige: String?
            if let link = treffer(#"\|\s*Verein\s*=\s*\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: zeile).first {
                artikel = link[0]
                anzeige = link.count > 1 && !link[1].isEmpty ? link[1] : link[0]
            } else if let flagge = treffer(#"\|\s*Verein\s*=\s*\{\{[A-Z]{2,3}\|Ziel=([^}|]+)"#, in: zeile).first {
                // z. B. walisische Vereine: {{WAL|Ziel=Swansea City}}
                artikel = flagge[0]
                anzeige = flagge[0]
            }
            guard let artikel, let anzeige else { continue }
            let bereinigterArtikel = artikel.components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
            let bereinigteAnzeige = anzeige.trimmingCharacters(in: .whitespaces)
            // Viele Seiten haben mehrere Tabellen (Heim/Auswärts, Meistergruppe …) – jeden Verein nur einmal
            guard gesehen.insert((staffel ?? "") + "|" + bereinigteAnzeige).inserted else { continue }
            ergebnis.append(TabellenEintrag(artikel: bereinigterArtikel, anzeige: bereinigteAnzeige, staffel: staffel))
        }
        return ergebnis
    }

    /// Englische Wikipedia: Vorlage "Sports table" – nur die Teams aus "team_order" der ersten Tabelle
    /// (weitere Tabellen auf der Seite, z. B. Relegation, enthalten oft Vereine anderer Ligen)
    static func vereineAusEnglischerSeite(_ seite: String) -> [TabellenEintrag] {
        // Kommentare entfernen – darin stehen oft auskommentierte Teams
        let text = seite.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        // Alle Tabellen der Seite durchprobieren: Die erste ist manchmal z. B. eine Platzierungs-Übersicht
        let bloecke = tabellenBloecke(text)
        // Die erste Tabelle mit den meisten Vereinen (mindestens 8): Ligen mit zwei Gruppen
        // (Argentinien: Zone A und B mit je 15, danach die Gesamttabelle mit 30) sonst nur halb
        let alleEintraege = bloecke.map { eintraege(in: String($0)) }
        if let meiste = alleEintraege.map(\.count).max(), meiste >= 8,
           let beste = alleEintraege.first(where: { $0.count == meiste }) {
            return beste
        }
        return eintraege(in: bloecke.first.map(String.init) ?? text)
    }

    /// Vereine eines Tabellen-Blocks (Kürzel → "name_XYZ = [[Artikel|Anzeige]]" oder direkt "team1 = [[Artikel]]")
    private static func eintraege(in block: String) -> [TabellenEintrag] {
        var gesehen = Set<String>()
        return reihenfolge(in: block).compactMap { team in
            let gruppen: [String]?
            if team.contains("[[") {
                gruppen = treffer(#"\[\[([^\]|#]+)(?:\|([^\]]+))?\]\]"#, in: team).first
            } else {
                gruppen = treffer(#"\|\s*name_"# + NSRegularExpression.escapedPattern(for: team) + #"\s*=\s*[^\n\[]*\[\[([^\]|#]+)(?:\|([^\]]+))?\]\]"#, in: block).first
            }
            guard let gruppen else { return nil }
            let artikel = gruppen[0].trimmingCharacters(in: .whitespaces)
            guard gesehen.insert(artikel).inserted else { return nil }
            let anzeige = gruppen.count > 1 && !gruppen[1].isEmpty ? gruppen[1] : artikel
            return TabellenEintrag(artikel: artikel, anzeige: anzeige.trimmingCharacters(in: .whitespaces), staffel: nil)
        }
    }

    /// „|team_order=ABC, DEF, …“ – die Liste steht manchmal über mehrere Zeilen („|team_order=PRS\n,EST\n,SEP …“, Iran),
    /// deshalb bis zum nächsten „|“ lesen (ohne Kommentare)
    nonisolated private static func teamOrder(_ text: String) -> [String]? {
        let ohneKommentare = text.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        guard let liste = treffer(#"\|\s*team_order\s*=\s*([^|}]+)"#, in: ohneKommentare).first?.first else { return nil }
        let teams = liste.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return teams.isEmpty ? nil : teams
    }

    /// Reihenfolge der Teams innerhalb eines Tabellen-Blocks
    private static func reihenfolge(in text: String) -> [String] {
        if let liste = teamOrder(text) { return liste }
        var nachNummer: [Int: String] = [:]
        for gruppen in treffer(#"\|\s*team(\d+)\s*=\s*(\[\[[^\]]+\]\]|[^\s|<}]+)"#, in: text) {
            guard let nummer = Int(gruppen[0]) else { continue }
            if nachNummer[nummer] == nil { nachNummer[nummer] = gruppen[1] }
        }
        if !nachNummer.isEmpty {
            return nachNummer.keys.sorted().compactMap { nachNummer[$0] }
        }
        var gesehen = Set<String>()
        return treffer(#"\|\s*name_([^\s=|]+)\s*="#, in: text).compactMap { $0.first }.filter { gesehen.insert($0).inserted }
    }

    /// Alle Tabellen-Aufrufe der Seite ("Sports table", "sports results", "sports rbr table")
    private static func tabellenBloecke(_ text: String) -> [Substring] {
        guard let regex = try? NSRegularExpression(pattern: #"\{\{\s*#invoke:\s*sports[ _](?:table|results|rbr table)"#, options: [.caseInsensitive]) else { return [] }
        let starts = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text)?.lowerBound }
        let bloecke = starts.enumerated().map { index, start in
            let naechster = index + 1 < starts.count ? starts[index + 1] : text.endIndex
            let ende = text[start..<naechster].range(of: "</onlyinclude>")?.lowerBound ?? naechster
            return text[start..<ende]
        }
        // Zuerst die Ligatabelle, dann die Ergebnis-Matrix, zuletzt den Platzierungsverlauf
        func rang(_ block: Substring) -> Int {
            let kopf = block.prefix(40).lowercased()
            return kopf.contains("rbr") ? 2 : kopf.contains("results") ? 1 : 0
        }
        return bloecke.enumerated().sorted { (rang($0.element), $0.offset) < (rang($1.element), $1.offset) }.map(\.element)
    }

    /// Reihenfolge der Teams in der ersten "Sports table" der Seite.
    /// Zwei Schreibweisen: "|team_order=ABC, DEF, …" oder "|team1=ABC |team2=DEF …"
    nonisolated static func teamReihenfolge(_ seite: String) -> [String] {
        // Nur in der ersten Tabelle suchen – anderswo auf der Seite gibt es oft ähnliche Angaben
        let block = ersteSportsTabelle(seite)
        let text = block.isEmpty ? seite : String(block)
        if let liste = teamOrder(text) { return liste }
        var nachNummer: [Int: String] = [:]
        for gruppen in treffer(#"\|\s*team(\d+)\s*=\s*([^\s|<]+)"#, in: text) {
            guard let nummer = Int(gruppen[0]) else { continue }
            // Nur die erste Tabelle: spätere Tabellen fangen wieder bei team1 an
            if nachNummer[nummer] == nil { nachNummer[nummer] = gruppen[1] }
        }
        if !nachNummer.isEmpty {
            return nachNummer.keys.sorted().compactMap { nachNummer[$0] }
        }
        // Automatisch berechnete Tabellen: alle in der ersten Tabelle definierten Teams
        var gesehen = Set<String>()
        return treffer(#"\|\s*name_([^\s=|]+)\s*="#, in: text).compactMap { $0.first }.filter { gesehen.insert($0).inserted }
    }

    /// Text der ersten "Sports table" auf der Seite
    /// Gibt es mehrere Tabellen, gewinnt die erste mit den meisten Teams: Ligen mit Vorrunde in Gruppen
    /// (Uruguay: „Serie A“/„Serie B“ mit je 7 Teams, danach die Gesamttabelle mit 14) zeigen sonst nur eine Gruppe.
    nonisolated static func ersteSportsTabelle(_ text: String) -> Substring {
        var bloecke: [Substring] = []
        var suchStart = text.startIndex
        while let start = text.range(of: "{{#invoke:Sports table", range: suchStart..<text.endIndex) {
            let rest = text[start.upperBound...]
            let ende = [rest.range(of: "</onlyinclude>")?.lowerBound, rest.range(of: "{{#invoke:Sports table")?.lowerBound]
                .compactMap { $0 }.min() ?? rest.endIndex
            bloecke.append(text[start.lowerBound..<ende])
            suchStart = start.upperBound
        }
        guard bloecke.count > 1 else { return bloecke.first ?? "" }
        // Teams je Tabelle – nur bis zum nächsten Modulaufruf (danach folgen z. B. Ergebnis-Matrizen mit eigenen Namen)
        func anzahlTeams(_ block: Substring) -> Int {
            let tabelle = block.dropFirst(2)
            let nurTabelle = tabelle[..<(tabelle.range(of: "{{#invoke:", options: .caseInsensitive)?.lowerBound ?? tabelle.endIndex)]
            // Noch nicht begonnene Tabellen (Moldau: „Phase II“ mit 0 Spielen) zählen nicht
            let begonnen = nurTabelle.range(of: #"\|\s*(win|draw|loss)_[^\s=|]+\s*=\s*[1-9]"#, options: .regularExpression) != nil
                || nurTabelle.range(of: #"\|\s*match_[^\s=|]+\s*=\s*(\[\[[^\]|]*\|)?\s*\d+\s*[–-]\s*\d+"#, options: .regularExpression) != nil
            guard begonnen else { return 0 }
            return Set(treffer(#"\|\s*name_([^\s=|]+)\s*="#, in: String(nurTabelle)).compactMap(\.first)).count
        }
        let anzahlen = bloecke.map(anzahlTeams)
        guard let groesste = anzahlen.max(), groesste > anzahlen[0], let index = anzahlen.firstIndex(of: groesste) else { return bloecke[0] }
        return bloecke[index]
    }

    /// Hilfsfunktion: alle Treffer eines regulären Ausdrucks mit ihren Gruppen
    nonisolated static func treffer(_ muster: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: muster, options: [.anchorsMatchLines]) else { return [] }
        let bereich = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: bereich).map { treffer in
            (1..<treffer.numberOfRanges).map { i in
                Range(treffer.range(at: i), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }

    // MARK: - Zusammenführen

    /// Ordnet die neuen Tabellen den bekannten Vereinen zu.
    /// - Gibt das neue Verzeichnis und die Anzahl neu hinzugekommener Vereine zurück.
    static func zusammenfuehren(alt: [Verein], ergebnisse: [(LigaQuelle, [TabellenEintrag])]) -> ([Verein], Int) {
        let nachSchluessel = Dictionary(alt.compactMap { v in v.schluessel.map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        let nachArtikel = Dictionary(grouping: alt.filter { $0.schluessel != nil }) { $0.schluessel!.components(separatedBy: "|")[0] }
        let nachName = Dictionary(alt.map { ($0.land + "|" + $0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })

        var neu: [Verein] = []
        var verwendet = Set<String>()   // IDs bereits zugeordneter alter Einträge
        var anzahlNeu = 0

        for (quelle, eintraege) in ergebnisse {
            for eintrag in eintraege {
                let schluessel = "\(quelle.wiki):\(eintrag.artikel)|\(eintrag.anzeige)"
                let liga = quelle.liga + (eintrag.staffel.map { " " + $0 } ?? "")

                // 1. genau derselbe Eintrag, 2. eindeutig derselbe Artikel, 3. gleicher Name im selben Land
                let kandidatenArtikel = (nachArtikel["\(quelle.wiki):\(eintrag.artikel)"] ?? []).filter { !verwendet.contains($0.id) }
                let bekannt = [nachSchluessel[schluessel],
                               kandidatenArtikel.count == 1 ? kandidatenArtikel.first : nil,
                               nachName[quelle.land + "|" + eintrag.anzeige.lowercased()]]
                    .compactMap { $0 }
                    .first { !verwendet.contains($0.id) }

                if let bekannt {
                    verwendet.insert(bekannt.id)
                    neu.append(bekannt.mitLiga(liga, stufe: quelle.stufe, schluessel: schluessel))
                } else {
                    anzahlNeu += 1
                    neu.append(Verein(name: eintrag.anzeige, liga: liga, stufe: quelle.stufe, land: quelle.land,
                                      stadt: nil, bundesland: nil, gruendung: nil, stadion: nil, wappen: nil,
                                      schluessel: schluessel))
                }
            }
        }

        // Ligen, deren Seite nicht geladen werden konnte: bisherigen Stand behalten
        let aktualisiert = Set(ergebnisse.map { $0.0.land + "|\($0.0.stufe)|" + $0.0.liga })
        for verein in alt where !verwendet.contains(verein.id) && verein.hatLiga {
            let ligaOhneStaffel = LigaQuelle.alle.first { $0.land == verein.land && verein.liga.hasPrefix($0.liga) && $0.stufe == verein.stufe }
            if let quelle = ligaOhneStaffel, !aktualisiert.contains(quelle.land + "|\(quelle.stufe)|" + quelle.liga) {
                verwendet.insert(verein.id)
                neu.append(verein)
            }
        }

        // Alle übrigen (z. B. Absteiger aus der untersten Liga) bleiben mit ihren Infos, aber ohne Liga
        for verein in alt where !verwendet.contains(verein.id) {
            neu.append(verein.mitLiga("", stufe: verein.stufe))
        }

        // Doppelte Namen im selben Land (z. B. zweite Mannschaften) unterscheidbar machen
        var gezaehlt: [String: Int] = [:]
        neu = neu.map { verein in
            let schluessel = verein.land + "|" + verein.name.lowercased()
            gezaehlt[schluessel, default: 0] += 1
            return gezaehlt[schluessel]! > 1 ? verein.mitLiga(verein.liga, stufe: verein.stufe, name: verein.name + " II") : verein
        }
        return (neu, anzahlNeu)
    }
}
