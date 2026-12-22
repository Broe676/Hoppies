import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(MapKit)
import MapKit
#endif

/// Sucht das Heimstadion eines Vereins, wenn es im Verzeichnis fehlt (z. B. bei Aufsteigern nach der Ligen-Aktualisierung).
/// Reihenfolge:
/// 1. Wikidata: „Heimspielstätte“ des Vereins (mit Koordinaten und Kapazität)
/// 2. Wikipedia-Artikel des Vereins: Infobox „Stadion“ / „Spielort“ / „Spielstätte“ – bei zweiten Mannschaften der passende Abschnitt
/// 3. Apple Karten: Position des Stadions – oder der Sportplatz des Vereins –, aber nur im Umkreis von 25 km um den Vereinsort
/// Jede gefundene Position wird gegen den Vereinsort geprüft (gleichnamige Stadien/Orte, z. B. „Parkstadion“ oder „Hemmingen“).
enum StadionErgaenzung {

    /// Ergebnis der Suche
    struct Fund {
        var stadion: VereinsStadion
        /// Vereinsort, falls er bisher fehlte
        var stadt: String?
    }

    /// Höchstens so weit darf ein Treffer von Apple Karten vom Vereinsort entfernt sein
    private static let hoechstabstand: CLLocationDistance = 25_000
    /// Liegt ein Stadion weiter als das vom Vereinsort weg, ist es ein gleichnamiges anderes
    private static let hoechstabstandZumOrt: CLLocationDistance = 30_000

    // MARK: - Automatisch für fehlende Stadien

    /// Ergänzt Vereine ohne Stadion (bzw. ohne Position). Jeder Verein wird pro Saison nur einmal versucht,
    /// damit die App das Internet nicht jede Woche erneut für dieselben Vereine befragt.
    static func fehlendeErgaenzen(hoechstens: Int = 80) async {
        await gefundenePruefen()
        let daten = VereinsDaten.shared
        let saison = daten.saison
        var versucht = Set(UserDefaults.standard.stringArray(forKey: schluesselVersucht(saison)) ?? [])
        let offen = daten.vereine
            .filter { $0.hatLiga && ($0.stadion == nil || $0.stadion?.koordinate == nil) && !versucht.contains($0.id) }
            // Zuerst die ganz fehlenden Stadien, dann die ohne Position
            .sorted { ($0.stadion == nil ? 0 : 1) < ($1.stadion == nil ? 0 : 1) }
            .prefix(hoechstens)
        guard !offen.isEmpty else { return }

        var funde: [String: Fund] = [:]
        for verein in offen {
            if let fund = await suchen(fuer: verein) { funde[verein.id] = fund }
            versucht.insert(verein.id)
            // Kurze Pause, um Wikipedia, Wikidata und Apple Karten nicht zu belasten
            try? await Task.sleep(for: .milliseconds(600))
        }
        UserDefaults.standard.set(Array(versucht), forKey: schluesselVersucht(saison))
        if !funde.isEmpty { daten.stadienErgaenzen(funde) }
    }

    private static func schluesselVersucht(_ saison: String) -> String { "stadionSucheVersucht-" + saison }

    // MARK: - Nachprüfung bereits gefundener Positionen

    /// Prüft einmalig die Positionen, die die App früher selbst gefunden hat (ohne Gegenprüfung).
    /// Liegt ein Stadion zu weit vom Vereinsort weg, wird die Position verworfen und neu gesucht.
    /// Selbst festgelegte Heimstadien werden nicht angefasst.
    static func gefundenePruefen(hoechstens: Int = 60) async {
        let schluessel = "stadionPositionGeprueft-v1"
        var geprueft = Set(UserDefaults.standard.stringArray(forKey: schluessel) ?? [])
        let daten = VereinsDaten.shared
        let offen = daten.selbstGefundenePositionen.filter { !geprueft.contains($0.id) }.prefix(hoechstens)
        guard !offen.isEmpty else { return }

        var falsch: Set<String> = []
        for verein in offen {
            if let position = verein.stadion?.koordinate, await !plausibel(position, stadt: verein.stadt, verein: verein) {
                falsch.insert(verein.id)
            }
            geprueft.insert(verein.id)
            try? await Task.sleep(for: .milliseconds(300))
        }
        UserDefaults.standard.set(Array(geprueft), forKey: schluessel)
        guard !falsch.isEmpty else { return }
        daten.positionenVerwerfen(falsch)
        // Diese Vereine dürfen in dieser Saison noch einmal gesucht werden
        let versuchtSchluessel = schluesselVersucht(daten.saison)
        let versucht = (UserDefaults.standard.stringArray(forKey: versuchtSchluessel) ?? []).filter { !falsch.contains($0) }
        UserDefaults.standard.set(versucht, forKey: versuchtSchluessel)
    }

    /// Wie weit liegt eine Position vom Vereinsort entfernt? `nil`, wenn der Ort unbekannt ist.
    /// Wird beim selbst Festlegen eines Heimstadions für eine Warnung genutzt.
    static func abstandZumOrt(_ position: CLLocationCoordinate2D, verein: Verein) async -> CLLocationDistance? {
        guard let stadt = verein.stadt, !istRegion(stadt), let mitte = await ortsposition(stadt, verein: verein) else { return nil }
        return CLLocation(latitude: position.latitude, longitude: position.longitude)
            .distance(from: CLLocation(latitude: mitte.latitude, longitude: mitte.longitude))
    }

    /// Ab diesem Abstand zum Vereinsort gilt ein Stadion als unplausibel
    static var warnabstand: CLLocationDistance { hoechstabstandZumOrt }

    /// Liegt die Position nah genug am Vereinsort? Ohne bekannten Ort lässt sich nichts prüfen (dann `true`).
    private static func plausibel(_ position: CLLocationCoordinate2D, stadt: String?, verein: Verein) async -> Bool {
        guard let stadt, !istRegion(stadt), let mitte = await ortsposition(stadt, verein: verein) else { return true }
        let abstand = CLLocation(latitude: position.latitude, longitude: position.longitude)
            .distance(from: CLLocation(latitude: mitte.latitude, longitude: mitte.longitude))
        return abstand <= hoechstabstandZumOrt
    }

    // MARK: - Suche für einen Verein

    static func suchen(fuer verein: Verein) async -> Fund? {
        let (wiki, artikel) = artikelAusSchluessel(verein)
        let zweite = verein.name.range(of: #"\s(II|B|U ?2[13])$"#, options: .regularExpression) != nil
        // Bundesländer oder Länder sind kein Vereinsort (kommt in den Daten vereinzelt vor)
        var stadt = verein.stadt.flatMap { istRegion($0) ? nil : $0 }

        var name: String?
        var kapazitaet = verein.stadion?.kapazitaet
        var koordinate = verein.stadion?.koordinate
        var stadionArtikel: String?
        if let vorhanden = verein.stadion { name = vorhanden.name }

        // 0. Stadionliste der Saisonseite (z. B. Regionalligen: Name | Gemeinde | Verein | Kapazität) – gilt genau für diese Saison
        if name == nil, let eintrag = await stadionAusSaisonseite(verein) {
            name = eintrag.name
            stadionArtikel = eintrag.artikel
            kapazitaet = kapazitaet ?? eintrag.kapazitaet
            stadt = stadt ?? eintrag.gemeinde
        }

        if let artikel, let seite = await ladeArtikel(wiki: wiki, titel: artikel) {
            // 1. Wikidata (nicht bei zweiten Mannschaften – dort stünde das Stadion der Profis)
            if !zweite, seite.abschnitt == nil, let wd = await wikidataStadion(wiki: wiki, titel: seite.titel) {
                if !wd.name.isEmpty, name == nil || koordinate == nil {
                    name = name ?? wd.name
                    kapazitaet = kapazitaet ?? wd.kapazitaet
                    if name == wd.name { koordinate = koordinate ?? wd.koordinate }
                }
                stadt = stadt ?? wd.ort
            }
            // 2. Wikipedia-Infobox – bei zweiten Mannschaften ohne eigenen Artikel der passende Abschnitt im Artikel der Profis
            if name == nil {
                let eigenerArtikel = seite.titel.hasSuffix(" II") || seite.titel.contains("U23") || seite.titel.contains("U 23")
                let imArtikelDerProfis = seite.abschnitt != nil || (zweite && !eigenerArtikel)
                let bereich = imArtikelDerProfis ? abschnittZweiteMannschaft(seite.text, anker: seite.abschnitt, team: verein.name) : seite.text
                if let gefunden = bereich.flatMap(stadionAusText) {
                    name = gefunden.name
                    stadionArtikel = gefunden.artikel
                }
            }
            stadt = stadt ?? ortAusInfobox(seite.text)
            // Wikidata-Ort auch für zweite Mannschaften (der Sitz ist derselbe)
            if stadt == nil, let wd = await wikidataStadion(wiki: wiki, titel: seite.titel) { stadt = wd.ort }
        }

        // Position aus dem Artikel des Stadions (über Wikidata)
        if koordinate == nil, let stadionArtikel, let wd = await wikidataOrt(wiki: wiki, titel: stadionArtikel) {
            koordinate = wd.koordinate
            kapazitaet = kapazitaet ?? wd.kapazitaet
        }

        // Ort notfalls aus dem Vereinsnamen („TBS Pinneberg“ → „Pinneberg“)
        stadt = stadt ?? ortAusName(verein.name)

        // Gegenprüfung: Ein Stadion weit weg vom Vereinsort ist ein gleichnamiges anderes
        // (z. B. „Parkstadion“ in Gelsenkirchen statt in Neustrelitz) – dann lieber in der Nähe des Orts suchen
        if let position = koordinate, await !plausibel(position, stadt: stadt, verein: verein) {
            koordinate = nil
            kapazitaet = verein.stadion?.kapazitaet
        }

        // 3. Apple Karten – nur mit bekanntem Vereinsort, damit kein gleichnamiger Platz woanders gewählt wird
        if koordinate == nil, let stadt, let mitte = await ortsposition(stadt, verein: verein) {
            if let name {
                // Verschiedene Schreibweisen: mit Ort, mit Ortsteil aus dem Vereinsnamen („Clarholz“), nur der Name in der Umgebung
                var begriffe = ["\(name), \(stadt)", name]
                if let ortsteil = ortAusName(verein.name), ortsteil != stadt { begriffe.insert("\(name) \(ortsteil)", at: 1) }
                for begriff in begriffe {
                    if let treffer = await kartenSuche(begriff, nahe: mitte, nurSportstaetten: false, verein: verein, stadt: stadt) {
                        koordinate = treffer.placemark.coordinate
                        break
                    }
                }
            } else {
                // Kein Stadionname bekannt: den Sportplatz des Vereins suchen
                for begriff in ["\(verein.name) \(stadt)", "Sportplatz \(verein.name)", "\(ohneZusatz(verein.name)) Stadion \(stadt)"] {
                    if let treffer = await kartenSuche(begriff, nahe: mitte, nurSportstaetten: true, verein: verein, stadt: stadt) {
                        name = kartenname(treffer.name, verein: verein, stadt: stadt)
                        koordinate = treffer.placemark.coordinate
                        break
                    }
                }
            }
        }

        // Ein Ortsname ist kein Stadion („SV Darmstadt 98 II → Darmstadt“)
        if let n = name, let stadt, n.localizedCaseInsensitiveCompare(stadt) == .orderedSame || n.count < 4 { name = nil }
        guard var name, !name.isEmpty else { return nil }
        // Ganz allgemeine Namen („Fußballstadion“) mit dem Ort ergänzen
        if let stadt, !name.contains(" "), ["fußballstadion", "stadion", "sportplatz", "sportanlage", "sportpark"].contains(name.lowercased()) {
            name = "\(name), \(stadt)"
        }
        // Nichts Neues gefunden
        let neuerOrt = (verein.stadt == nil || istRegion(verein.stadt ?? "")) ? stadt : nil
        if verein.stadion?.name == name, koordinate == nil, neuerOrt == nil { return nil }
        return Fund(stadion: VereinsStadion(name: name, kapazitaet: kapazitaet,
                                            breitengrad: koordinate?.latitude, laengengrad: koordinate?.longitude),
                    stadt: neuerOrt)
    }

    // MARK: - Wikipedia

    private struct Seite {
        let titel: String
        let text: String
        /// Abschnitt aus einer Weiterleitung, z. B. "Zweite Mannschaft" bei "Borussia Dortmund II"
        let abschnitt: String?
    }

    /// "de:SV Meppen|SV Meppen II" → ("de", "SV Meppen")
    private static func artikelAusSchluessel(_ verein: Verein) -> (String, String?) {
        guard let schluessel = verein.schluessel, let doppelpunkt = schluessel.firstIndex(of: ":") else { return ("de", nil) }
        let wiki = String(schluessel[..<doppelpunkt])
        let rest = schluessel[schluessel.index(after: doppelpunkt)...]
        let artikel = rest.split(separator: "|").first.map(String.init)
        return (wiki, artikel?.isEmpty == false ? artikel : nil)
    }

    /// Lädt einen Artikel und merkt sich den Abschnitt einer Weiterleitung ("#WEITERLEITUNG [[Verein#Zweite Mannschaft]]")
    private static func ladeArtikel(wiki: String, titel: String) async -> Seite? {
        let teile = titel.components(separatedBy: "#")
        var aktuellerTitel = teile[0]
        var abschnitt = teile.count > 1 ? teile[1] : nil
        for _ in 0..<3 {
            guard let text = await rohtext(wiki: wiki, titel: aktuellerTitel) else { return nil }
            guard let ziel = LigenAktualisierung.treffer(#"^#(?:WEITERLEITUNG|REDIRECT)\s*\[\[([^\]]+)\]\]"#, in: text).first?.first else {
                return Seite(titel: aktuellerTitel, text: text, abschnitt: abschnitt)
            }
            let zielTeile = ziel.components(separatedBy: "#")
            aktuellerTitel = zielTeile[0]
            if zielTeile.count > 1 { abschnitt = zielTeile[1] }
        }
        return nil
    }

    /// Rohtext eines Artikels – über den gemeinsamen Zwischenspeicher (ohne Weiterleitung folgen, das macht `ladeArtikel`)
    private static func rohtext(wiki: String, titel: String) async -> String? {
        await WikipediaSpeicher.shared.text(wiki: "roh-" + wiki, titel: titel) { await rohtextDirekt(wiki: wiki, titel: titel) }
    }

    private static func rohtextDirekt(wiki: String, titel: String) async -> String? {
        var komponenten = URLComponents(string: Fernsteuerung.adresse(.wikipedia).replacingOccurrences(of: "{wiki}", with: wiki))
        komponenten?.queryItems = [URLQueryItem(name: "title", value: titel), URLQueryItem(name: "action", value: "raw")]
        guard let url = komponenten?.url, let daten = await abrufen(url) else { return nil }
        return String(data: daten, encoding: .utf8)
    }

    /// Abschnitt der zweiten Mannschaft (über den Anker der Weiterleitung, den Teamnamen oder typische Überschriften)
    private static func abschnittZweiteMannschaft(_ text: String, anker: String?, team: String) -> String? {
        let typisch = #"(?:Zweite Mannschaft|II\. Mannschaft|U ?23|U ?21|Reserve|Second team|Reserves|B team|"# + NSRegularExpression.escapedPattern(for: team) + #")[^=\n]*"#
        let muster = anker.map { NSRegularExpression.escapedPattern(for: $0.replacingOccurrences(of: "_", with: " ")) } ?? typisch
        guard let start = text.range(of: #"\n(=+)\s*"# + muster + #"\s*=+"#, options: .regularExpression) else { return nil }
        let rest = text[start.upperBound...]
        // Bis zur nächsten Überschrift gleicher oder höherer Ebene (vereinfacht: nächste Überschrift mit „==“ am Zeilenanfang)
        let ende = rest.range(of: #"\n==[^=]"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
        return String(rest[..<ende])
    }

    /// Stadion aus der Infobox („stadion = [[Holstein-Stadion]]“) oder dem ersten passenden Link im Text
    private static func stadionAusText(_ text: String) -> (name: String, artikel: String?)? {
        let felder = #"(?:stadion|spielort|spielstätte|heimspielstätte|ground|stadium)"#
        if let wert = LigenAktualisierung.treffer(#"(?im)^\s*\|\s*"# + felder + #"\s*=\s*(.+)$"#, in: text).first?.first,
           let fund = ersterEintrag(wert) {
            return fund
        }
        // Link auf eine Sportstätte – nur in einem Satz über die Heimspiele („trägt seine Heimspiele im … aus“)
        let link = #"(?:Heimspiel|Heimstätte|Spielstätte|austrägt|trägt|spielt|finden|statt)[^.\n]{0,120}?\[\[([^\]|]*(?:[Ss]tadion|[Ss]portpark|[Ss]portplatz|[Ss]portanlage|[Aa]rena|[Kk]ampfbahn|[Ss]portzentrum|[Ss]portfeld|[Ww]aldstadion)[^\]|]*)(?:\|([^\]]*))?\]\]"#
        if let treffer = LigenAktualisierung.treffer(link, in: text).first {
            // „[[TSG Balingen Fußball#Bizerba-Arena|Bizerba-Arena]]“: angezeigter Text bzw. Abschnitt als Name
            let ziel = treffer[0].components(separatedBy: "#")
            let name = treffer.count > 1 && !treffer[1].isEmpty ? treffer[1] : (ziel.count > 1 ? ziel[1] : ziel[0])
            return (bereinigt(name), ziel.count > 1 ? nil : ziel[0])
        }
        return nil
    }

    /// Erster Eintrag eines Infobox-Werts („Johannes-May-Stadion,<br />Stadion am …“ → „Johannes-May-Stadion“)
    private static func ersterEintrag(_ wert: String) -> (name: String, artikel: String?)? {
        var rein = wert.replacingOccurrences(of: #"<ref[^>]*/>|<ref[^>]*>.*?</ref>"#, with: "", options: .regularExpression)
        rein = rein.components(separatedBy: CharacterSet(charactersIn: ";")).first ?? rein
        rein = rein.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression).components(separatedBy: "\n").first ?? rein
        if let link = LigenAktualisierung.treffer(#"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: rein).first {
            let name = link.count > 1 && !link[1].isEmpty ? link[1] : link[0]
            return (bereinigt(name), link[0].components(separatedBy: "#")[0])
        }
        let name = bereinigt(rein.components(separatedBy: ",").first ?? rein)
        guard name.count >= 3, !name.hasPrefix("{{") else { return nil }
        return (name, nil)
    }

    private static func bereinigt(_ text: String) -> String {
        text.replacingOccurrences(of: #"\{\{[^}]*\}\}|'''?|\[\[|\]\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\(.*\)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Vereinsort aus der Infobox („Sitz = [[Dortmund]]“, „Ort = …“)
    private static func ortAusInfobox(_ text: String) -> String? {
        guard let wert = LigenAktualisierung.treffer(#"(?im)^\s*\|\s*(?:sitz|ort|vereinssitz|city|location)\s*=\s*(.+)$"#, in: text).first?.first else { return nil }
        // Links ohne Straßen, Sportstätten, Bundesländer und Länder – der letzte ist meist der Ort
        let unpassend = #"(?i)(straße|str\.|weg\b|allee|platz|ring\b|arena|stadion|datei:|deutschland|bayern|hessen|sachsen|thüringen|brandenburg|niedersachsen|nordrhein|westfalen|rheinland|saarland|schleswig|holstein$|mecklenburg|baden|württemberg|^berlin$|^hamburg$|^bremen$)"#
        let links = LigenAktualisierung.treffer(#"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: wert)
            .map { $0.count > 1 && !$0[1].isEmpty ? $0[1] : $0[0] }
            .filter { $0.range(of: unpassend, options: .regularExpression) == nil || ["Berlin", "Hamburg", "Bremen"].contains($0) }
        var ort = links.last ?? ""
        if ort.isEmpty {
            // Ohne Link: letzter Teil nach Zeilenumbruch bzw. Komma, Postleitzahl entfernen („Bahnhofstraße 20<br />72336 Balingen“)
            let teile = wert.replacingOccurrences(of: #"<br\s*/?>"#, with: ",", options: .regularExpression).components(separatedBy: ",")
            ort = teile.last { $0.range(of: unpassend, options: .regularExpression) == nil && !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
            ort = ort.replacingOccurrences(of: #"\b\d{4,5}\b"#, with: "", options: .regularExpression)
        }
        let rein = bereinigt(ort)
        return rein.count >= 3 && rein.rangeOfCharacter(from: .decimalDigits) == nil ? rein : nil
    }

    // MARK: - Saisonseite

    private struct SaisonEintrag {
        let name: String
        let artikel: String?
        let gemeinde: String?
        let kapazitaet: Int?
    }

    /// Bereits geladene Saisonseiten (eine Seite gilt für alle Vereine der Liga)
    private static var saisonseiten: [String: String] = [:]

    /// Sucht den Verein in der Stadionliste der Saisonseite seiner Liga
    private static func stadionAusSaisonseite(_ verein: Verein) async -> SaisonEintrag? {
        guard let liga = Ligenverzeichnis.laender.first(where: { $0.code == verein.land })?.ligen.first(where: { $0.name == verein.liga }),
              let (quelle, _) = TabellenDienst.quelle(fuer: liga), quelle.wiki == "de" else { return nil }
        let titel = quelle.titel(fuer: .aktuell)
        if saisonseiten[titel] == nil { saisonseiten[titel] = await LigenAktualisierung.ladeSeite(wiki: "de", titel: titel) ?? "" }
        guard let text = saisonseiten[titel], !text.isEmpty,
              let kopf = text.range(of: #"\n=+\s*(?:Stadien|Spielstätten)[^=\n]*=+"#, options: .regularExpression),
              let anfang = text[kopf.upperBound...].range(of: "{|"),
              let ende = text[anfang.upperBound...].range(of: "\n|}") else { return nil }
        let tabelle = text[anfang.lowerBound..<ende.lowerBound]

        // Zellen über mehrere Zeilen („rowspan“) für die folgenden Zeilen merken
        var uebertrag: [Int: (inhalt: String, rest: Int)] = [:]
        for zeile in tabelle.components(separatedBy: "\n|-").dropFirst() {
            var zellen: [(inhalt: String, zeilen: Int)] = []
            for teil in zeile.split(separator: "\n") where teil.hasPrefix("|") && !teil.hasPrefix("|}") && !teil.hasPrefix("|+") {
                for roh in teil.dropFirst().components(separatedBy: "||") { zellen.append(zelle(roh)) }
            }
            guard !zellen.isEmpty else { continue }
            var spalten: [String] = []
            var naechste = 0
            for spalte in 0..<4 {
                if let u = uebertrag[spalte], u.rest > 0 {
                    spalten.append(u.inhalt)
                    uebertrag[spalte] = u.rest > 1 ? (u.inhalt, u.rest - 1) : nil
                } else if naechste < zellen.count {
                    let z = zellen[naechste]
                    naechste += 1
                    spalten.append(z.inhalt)
                    if z.zeilen > 1 { uebertrag[spalte] = (z.inhalt, z.zeilen - 1) }
                }
            }
            guard spalten.count == 4, passt(spalten[2], zu: verein) else { continue }
            let stadion = linkOderText(spalten[0])
            let gemeinde = linkOderText(spalten[1]).name
            let kapazitaet = Int(spalten[3].components(separatedBy: CharacterSet(charactersIn: "<{(")).first?.filter(\.isNumber) ?? "")
            guard !stadion.name.isEmpty else { return nil }
            return SaisonEintrag(name: stadion.name, artikel: stadion.artikel, gemeinde: gemeinde.isEmpty ? nil : gemeinde, kapazitaet: kapazitaet)
        }
        return nil
    }

    /// Zelle ohne Angaben wie `rowspan="2" |`, mit Anzahl der Zeilen
    private static func zelle(_ roh: String) -> (inhalt: String, zeilen: Int) {
        var inhalt = roh
        var zeilen = 1
        if let strich = roh.firstIndex(of: "|") {
            let vorne = roh[..<strich]
            if vorne.contains("="), !vorne.contains("[["), !vorne.contains("{{") {
                inhalt = String(roh[roh.index(after: strich)...])
                if let anzahl = LigenAktualisierung.treffer(#"rowspan\s*=\s*"?(\d+)"#, in: String(vorne)).first?.first { zeilen = Int(anzahl) ?? 1 }
            }
        }
        return (inhalt.trimmingCharacters(in: .whitespaces), zeilen)
    }

    /// „[[Ruhrstadion]]{{FN|B}}“ → („Ruhrstadion“, „Ruhrstadion“); „[[Oldenburg (Oldb)|Oldenburg]]“ → („Oldenburg“, …)
    private static func linkOderText(_ zelle: String) -> (name: String, artikel: String?) {
        if let link = LigenAktualisierung.treffer(#"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: zelle).first {
            let name = link.count > 1 && !link[1].isEmpty ? link[1] : link[0]
            return (bereinigt(name), link[0].components(separatedBy: "#")[0])
        }
        return (bereinigt(zelle), nil)
    }

    /// Steht in der Zelle dieser Verein? („VfB Oldenburg“ oder „[[VfL Bochum#Zweite Mannschaft|VfL Bochum II]]“)
    private static func passt(_ zelle: String, zu verein: Verein) -> Bool {
        let (name, _) = linkOderText(zelle)
        return name.localizedCaseInsensitiveCompare(verein.name) == .orderedSame
            || (verein.aliase ?? []).contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    // MARK: - Wikidata

    private struct WikidataOrt {
        let name: String
        let kapazitaet: Int?
        let koordinate: CLLocationCoordinate2D?
        /// Sitz des Vereins (nur bei der Vereinsabfrage)
        var ort: String?
    }

    /// Heimspielstätte (P115) des Vereins mit Name, Position und Kapazität
    private static func wikidataStadion(wiki: String, titel: String) async -> WikidataOrt? {
        guard let verein = await wikidataObjekt(parameter: ["sites": wiki + "wiki", "titles": titel]) else { return nil }
        let ortID = aktuelleWerte(verein, "P159").first ?? aktuelleWerte(verein, "P131").first
        var ort: String?
        if let ortID, let o = await wikidataObjekt(parameter: ["ids": ortID]) { ort = bezeichnung(o) }
        guard let stadionID = aktuelleWerte(verein, "P115").first,
              let stadion = await wikidataObjekt(parameter: ["ids": stadionID]),
              let name = bezeichnung(stadion) else {
            // Kein Stadion eingetragen – aber vielleicht der Ort
            return ort.map { WikidataOrt(name: "", kapazitaet: nil, koordinate: nil, ort: $0) }
        }
        return WikidataOrt(name: name, kapazitaet: kapazitaet(stadion), koordinate: koordinate(stadion), ort: ort)
    }

    /// Position und Kapazität zu einem Wikipedia-Artikel (z. B. des Stadions)
    private static func wikidataOrt(wiki: String, titel: String) async -> WikidataOrt? {
        guard let objekt = await wikidataObjekt(parameter: ["sites": wiki + "wiki", "titles": titel]) else { return nil }
        return WikidataOrt(name: bezeichnung(objekt) ?? titel, kapazitaet: kapazitaet(objekt), koordinate: koordinate(objekt))
    }

    /// Läuft nicht auf dem Hauptthread – die Antworten können groß sein
    nonisolated private static func wikidataObjekt(parameter: [String: String]) async -> [String: Any]? {
        var komponenten = URLComponents(string: "https://www.wikidata.org/w/api.php")
        komponenten?.queryItems = (["action": "wbgetentities", "format": "json", "props": "labels|claims", "languages": "de|en"].merging(parameter) { $1 })
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = komponenten?.url, let daten = await abrufen(url),
              let json = try? JSONSerialization.jsonObject(with: daten) as? [String: Any],
              let objekte = json["entities"] as? [String: Any] else { return nil }
        return objekte.values.compactMap { $0 as? [String: Any] }.first { $0["missing"] == nil }
    }

    /// Werte einer Eigenschaft, die noch gelten (ohne Enddatum), bevorzugte zuerst
    private static func aktuelleWerte(_ objekt: [String: Any], _ eigenschaft: String) -> [String] {
        let aussagen = ((objekt["claims"] as? [String: Any])?[eigenschaft] as? [[String: Any]]) ?? []
        return aussagen
            .filter { (($0["qualifiers"] as? [String: Any])?["P582"]) == nil }
            .sorted { ($0["rank"] as? String == "preferred" ? 0 : 1) < ($1["rank"] as? String == "preferred" ? 0 : 1) }
            .compactMap { aussage in
                let wert = ((aussage["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any]
                return wert?["id"] as? String
            }
    }

    private static func wert(_ objekt: [String: Any], _ eigenschaft: String) -> [String: Any]? {
        let aussagen = ((objekt["claims"] as? [String: Any])?[eigenschaft] as? [[String: Any]]) ?? []
        return aussagen.lazy.compactMap { (($0["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any] }.first
    }

    private static func bezeichnung(_ objekt: [String: Any]) -> String? {
        let namen = objekt["labels"] as? [String: Any]
        return ((namen?["de"] ?? namen?["en"]) as? [String: Any])?["value"] as? String
    }

    private static func koordinate(_ objekt: [String: Any]) -> CLLocationCoordinate2D? {
        guard let w = wert(objekt, "P625"), let breite = w["latitude"] as? Double, let laenge = w["longitude"] as? Double else { return nil }
        return CLLocationCoordinate2D(latitude: breite, longitude: laenge)
    }

    private static func kapazitaet(_ objekt: [String: Any]) -> Int? {
        (wert(objekt, "P1083")?["amount"] as? String).flatMap { Double($0) }.map { Int($0) }
    }

    // MARK: - Apple Karten

    /// Bereits gesuchte Orte (ein Ort wird nur einmal gesucht)
    private static var orte: [String: CLLocationCoordinate2D] = [:]

    /// Mittelpunkt des Vereinsorts
    /// Position des Vereinsorts – mit Bundesland, damit z. B. Hemmingen bei Hannover und nicht bei Stuttgart gefunden wird
    private static func ortsposition(_ stadt: String, verein: Verein) async -> CLLocationCoordinate2D? {
        let teile = [stadt, verein.bundesland, verein.landName].compactMap { $0 }.filter { !$0.isEmpty }
        let schluessel = teile.joined(separator: "|")
        if let bekannt = orte[schluessel] { return bekannt }
        let anfrage = MKLocalSearch.Request()
        anfrage.naturalLanguageQuery = teile.joined(separator: ", ")
        anfrage.resultTypes = .address
        let position = await suche(anfrage)?.first?.placemark.coordinate
        if let position { orte[schluessel] = position }
        return position
    }

    /// Apple Karten erlaubt nur eine begrenzte Zahl Suchen pro Minute – bei „zu viele Anfragen“ kurz warten und noch einmal versuchen
    private static func suche(_ anfrage: MKLocalSearch.Request) async -> [MKMapItem]? {
        for versuch in 0..<3 {
            do {
                return try await MKLocalSearch(request: anfrage).start().mapItems
            } catch let fehler as MKError where fehler.code == .loadingThrottled {
                try? await Task.sleep(for: .seconds(20 * (versuch + 1)))
            } catch {
                return nil
            }
        }
        return nil
    }

    /// Klingt der Name nach einem anderen Verein? („Sportplatz SV Fortuna Müllekoven“ bei „SC Fortuna Köln II“)
    private static func fremderVerein(_ name: String, verein: Verein) -> Bool {
        let kuerzel = #"\b(SV|FC|TuS|TSV|SC|VfB|VfL|VfR|SpVgg|SpVg|FSV|SG|DJK|TSG|BSC|ASV|ESV|TV|TB|SSV|MSV|BV|FV|SF|SuS)\b"#
        guard name.range(of: kuerzel, options: .regularExpression) != nil else { return false }
        // Gehört zum Verein, wenn ein markantes Wort des Vereinsnamens vorkommt (z. B. „Hiltrup“)
        let alle: [String] = ohneZusatz(verein.name).split(separator: " ").map(String.init)
        let woerter: [String] = alle.filter { (wort: String) -> Bool in
            let lang = wort.count >= 4
            let keinKuerzel = wort.range(of: kuerzel, options: .regularExpression) == nil
            let ohneZiffern = wort.rangeOfCharacter(from: .decimalDigits) == nil
            return lang && keinKuerzel && ohneZiffern
        }
        let alleImNamen = woerter.allSatisfy { name.localizedCaseInsensitiveContains($0) }
        return woerter.isEmpty || !alleImNamen
    }

    /// Bester Treffer in der Nähe des Vereinsorts – Stadien und Fußballplätze bevorzugt.
    /// `verein`: Treffer, die nach einem anderen Verein benannt sind (z. B. „Sportplatz SV Fortuna Müllekoven“), werden ausgelassen.
    private static func kartenSuche(_ begriff: String, nahe mitte: CLLocationCoordinate2D, nurSportstaetten: Bool, verein: Verein? = nil, stadt: String? = nil) async -> MKMapItem? {
        let anfrage = MKLocalSearch.Request()
        anfrage.naturalLanguageQuery = begriff
        anfrage.region = MKCoordinateRegion(center: mitte, latitudinalMeters: hoechstabstand * 2, longitudinalMeters: hoechstabstand * 2)
        anfrage.resultTypes = nurSportstaetten ? .pointOfInterest : [.pointOfInterest, .address]
        guard let treffer = await suche(anfrage) else { return nil }
        let ort = CLLocation(latitude: mitte.latitude, longitude: mitte.longitude)
        let nahe = treffer.filter { eintrag in
            let abstand = CLLocation(latitude: eintrag.placemark.coordinate.latitude, longitude: eintrag.placemark.coordinate.longitude).distance(from: ort)
            guard abstand <= hoechstabstand else { return false }
            let name = eintrag.name ?? ""
            // Nicht der Ort selbst
            if let stadt, name.localizedCaseInsensitiveCompare(stadt) == .orderedSame { return false }
            // Nicht nach einem anderen Verein benannt
            if let verein, fremderVerein(name, verein: verein) { return false }
            return true
        }
        // „Fußballplatz“ gibt es als Kategorie erst ab iOS 18
        var sport: Set<MKPointOfInterestCategory> = [.stadium]
        if #available(iOS 18.0, *) { sport.insert(.soccer) }
        if let bester = nahe.first(where: { $0.pointOfInterestCategory.map(sport.contains) ?? false }) { return bester }
        // Ohne Kategorie: nur Treffer, deren Name nach Sportstätte klingt (nicht z. B. die Geschäftsstelle)
        let sportname = #"(?i)(stadion|sportplatz|sportpark|sportanlage|sportzentrum|sportfeld|arena|kampfbahn|platz|park)"#
        if let benannt = nahe.first(where: { ($0.name ?? "").range(of: sportname, options: .regularExpression) != nil }) { return benannt }
        return nurSportstaetten ? nil : nahe.first
    }

    /// Bundesland oder Land statt Ort?
    private static func istRegion(_ text: String) -> Bool {
        let regionen: Set<String> = ["deutschland", "bayern", "hessen", "sachsen", "sachsen-anhalt", "thüringen", "brandenburg", "niedersachsen",
                                     "nordrhein-westfalen", "rheinland-pfalz", "saarland", "schleswig-holstein", "mecklenburg-vorpommern", "baden-württemberg"]
        return regionen.contains(text.lowercased())
    }

    /// Name eines Apple-Karten-Treffers: allgemeine Namen („Stadion 1“) oder der Vereinsname werden verständlich ergänzt
    private static func kartenname(_ name: String?, verein: Verein, stadt: String) -> String {
        let sportwort = #"(?i)(stadion|sportplatz|sportpark|sportanlage|sportzentrum|sportfeld|arena|kampfbahn|platz|park)"#
        // Treffer ist der Verein selbst („Turn- und Sportverein Woltmershausen“) – dann „Sportplatz <Verein>“
        let markant = ohneZusatz(verein.name).split(separator: " ").map(String.init).filter { $0.count >= 5 }
        let istVerein = name.map { n in n.range(of: sportwort, options: .regularExpression) == nil && markant.contains { n.localizedCaseInsensitiveContains($0) } } ?? true
        guard let name, !name.isEmpty, !istVerein, name.localizedCaseInsensitiveCompare(verein.name) != .orderedSame else {
            return String(localized: "Sportplatz \(verein.name)")
        }
        let allgemein = name.split(separator: " ").count <= 2 && (name.rangeOfCharacter(from: .decimalDigits) != nil || ["sportplatz", "stadion", "sportanlage", "fußballplatz"].contains(name.lowercased()))
        return allgemein ? "\(name), \(stadt)" : name
    }

    /// Letztes Wort des Vereinsnamens als Ort („TSG Balingen“ → „Balingen“, „Arminia Bielefeld II“ → „Bielefeld“)
    private static func ortAusName(_ name: String) -> String? {
        let woerter = ohneZusatz(name).split(separator: " ").map(String.init)
            .filter { $0.count >= 4 && $0.rangeOfCharacter(from: .decimalDigits) == nil && $0 != $0.uppercased() }
        return woerter.last
    }

    private static func ohneZusatz(_ name: String) -> String {
        name.replacingOccurrences(of: #"\s+(II|B|U ?2[13])$"#, with: "", options: .regularExpression)
    }

    // MARK: - Netz

    nonisolated private static func abrufen(_ url: URL) async -> Data? {
        var anfrage = URLRequest(url: url, timeoutInterval: 30)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return daten
    }
}
