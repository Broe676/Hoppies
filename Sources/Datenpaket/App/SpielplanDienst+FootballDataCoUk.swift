import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// football-data.co.uk: frei nutzbare CSV-Dateien mit allen Ergebnissen der laufenden Saison (rund 37 Ligen),
/// meist am Tag nach dem Spiel aktualisiert. Kommende Spiele stehen dort nur für die nächsten Tage –
/// die Quelle dient daher vor allem als Gegenprobe für Ergebnisse und als Spielplan für Ligen ohne andere Quelle.
extension SpielplanDienst {
    /// Liga-ID → Kürzel bei football-data.co.uk. „neu:“ = Datei im Ordner „new“ (alle Saisons in einer Datei)
    nonisolated static let footballDataCoUkLigen: [String: String] = [
        "GB-ENG|Premier League": "E0", "GB-ENG|Championship": "E1", "GB-ENG|League One": "E2", "GB-ENG|League Two": "E3",
        "DE|Bundesliga": "D1", "DE|2. Bundesliga": "D2",
        "GB-SCT|Premiership": "SC0", "GB-SCT|Championship": "SC1",
        "IT|Serie A": "I1", "IT|Serie B": "I2", "ES|LaLiga": "SP1", "ES|LaLiga Hypermotion": "SP2",
        "FR|Ligue 1": "F1", "FR|Ligue 2": "F2", "NL|Eredivisie": "N1", "BE|Jupiler Pro League": "B1",
        "PT|Primeira Liga": "P1", "TR|Süper Lig": "T1", "GR|Super League": "G1",
        "AT|Bundesliga": "neu:AUT", "CH|Super League": "neu:SWZ", "DK|Superliga": "neu:DNK", "NO|Eliteserien": "neu:NOR",
        "SE|Allsvenskan": "neu:SWE", "PL|Ekstraklasa": "neu:POL", "RO|Liga I": "neu:ROU", "IE|Premier Division": "neu:IRL",
        "JP|J1 League": "neu:JPN", "US|Major League Soccer": "neu:USA", "BR|Série A": "neu:BRA",
        "AR|Liga Profesional": "neu:ARG", "MX|Liga MX": "neu:MEX", "CN|Super League": "neu:CHN", "FI|Veikkausliiga": "neu:FIN"
    ]

    /// Ergebnisse (und Spiele der nächsten Tage) von football-data.co.uk
    static func ladeFootballDataCoUk(_ ligaID: String, ligaName: String, kandidaten: [Verein]) async -> [Spiel] {
        guard let kuerzel = footballDataCoUkLigen[ligaID] else { return [] }
        let saison = Saison.aktuell
        let neu = kuerzel.hasPrefix("neu:")
        let pfad = neu
            ? "new/\(kuerzel.dropFirst(4)).csv"
            : "mmz4281/" + String(format: "%02d%02d", saison.startJahr % 100, (saison.startJahr + 1) % 100) + "/\(kuerzel).csv"
        guard let url = URL(string: "https://www.football-data.co.uk/" + pfad),
              let daten = await coUkLaden(url) else { return [] }
        // Kommende Spiele der nächsten Tage (nur für die Ligen der Hauptdateien)
        let vorschau = neu ? nil : await coUkVorschau()
        let kalenderjahr = neu && !(ligaID.hasPrefix("AT|") || ligaID.hasPrefix("CH|") || ligaID.hasPrefix("DK|")
                                    || ligaID.hasPrefix("PL|") || ligaID.hasPrefix("RO|") || ligaID.hasPrefix("JP|") || ligaID.hasPrefix("MX|"))
        let saisonText = kalenderjahr ? String(Saison.aktuellesKalenderjahr) : "\(saison.startJahr)/\(saison.startJahr + 1)"
        return await Hintergrund.ausfuehren {
            var spiele = coUkAuswerten(daten, kuerzel: neu ? nil : kuerzel, saison: neu ? saisonText : nil,
                                       ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)
            if let vorschau {
                let kommend = coUkAuswerten(vorschau, kuerzel: kuerzel, saison: nil, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)
                let bekannt = Set(spiele.map { $0.heim + "|" + $0.gast })
                spiele += kommend.filter { !bekannt.contains($0.heim + "|" + $0.gast) }
            }
            return spiele
        }
    }

    /// Die Datei mit den Spielen der nächsten Tage – einmal je Lauf laden und merken
    @MainActor private static var coUkVorschauSpeicher: (Date, Data)?
    private static func coUkVorschau() async -> Data? {
        if let (zeit, daten) = coUkVorschauSpeicher, Date.now.timeIntervalSince(zeit) < 3600 { return daten }
        guard let url = URL(string: "https://www.football-data.co.uk/fixtures.csv"), let daten = await coUkLaden(url) else { return nil }
        coUkVorschauSpeicher = (.now, daten)
        return daten
    }

    /// football-data.co.uk liefert nur an Browser-Kennungen zuverlässig aus
    private static func coUkLaden(_ url: URL) async -> Data? {
        var anfrage = URLRequest(url: url, timeoutInterval: 60)
        anfrage.setValue("Mozilla/5.0 (Macintosh) " + AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200, !daten.isEmpty else { return nil }
        return daten
    }

    /// CSV auswerten. Hauptdateien: Div, Date, Time, HomeTeam, AwayTeam, FTHG, FTAG.
    /// Dateien im Ordner „new“: Country, League, Season, Date, Time, Home, Away, HG, AG – nur die laufende Saison.
    /// Zeiten sind britische Ortszeit.
    nonisolated static func coUkAuswerten(_ daten: Data, kuerzel: String?, saison: String?, ligaID: String, ligaName: String,
                                          kandidaten: [Verein]) -> [Spiel] {
        guard var text = String(data: daten, encoding: .utf8) ?? String(data: daten, encoding: .isoLatin1) else { return [] }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let zeilen = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let kopf = zeilen.first?.components(separatedBy: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) else { return [] }
        func spalte(_ namen: String...) -> Int? { namen.lazy.compactMap { kopf.firstIndex(of: $0) }.first }
        guard let iDatum = spalte("Date"), let iHeim = spalte("HomeTeam", "Home"), let iGast = spalte("AwayTeam", "Away") else { return [] }
        let iZeit = spalte("Time"), iTH = spalte("FTHG", "HG"), iTG = spalte("FTAG", "AG"), iDiv = spalte("Div"), iSaison = spalte("Season")

        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "Europe/London")
        // Erst alle Zeilen lesen, dann alle Namen auf einmal zuordnen (Schutz vor Doppel-Zuordnungen)
        var roh: [(anstoss: Date, heim: String, gast: String, toreHeim: Int?, toreGast: Int?)] = []
        for zeile in zeilen.dropFirst() {
            let f = zeile.components(separatedBy: ",")
            func wert(_ i: Int?) -> String? {
                guard let i, i < f.count else { return nil }
                let w = f[i].trimmingCharacters(in: .whitespaces)
                return w.isEmpty ? nil : w
            }
            if let kuerzel, let div = wert(iDiv), div != kuerzel { continue }
            if let saison, let s = wert(iSaison), s != saison { continue }
            guard let datumText = wert(iDatum), let heimRoh = wert(iHeim), let gastRoh = wert(iGast) else { continue }
            let zeit = wert(iZeit) ?? "15:00"
            format.dateFormat = datumText.count == 8 ? "dd/MM/yy HH:mm" : "dd/MM/yyyy HH:mm"
            guard let anstoss = format.date(from: datumText + " " + zeit) else { continue }
            let toreHeim = wert(iTH).flatMap { Int($0) }, toreGast = wert(iTG).flatMap { Int($0) }
            roh.append((anstoss, coUkKuerzel[heimRoh] ?? heimRoh, coUkKuerzel[gastRoh] ?? gastRoh, toreHeim, toreGast))
        }
        let namen = namenZuordnen(Set(roh.flatMap { [$0.heim, $0.gast] }), kandidaten)
        return roh.map { r in
            let heim = namen[r.heim] ?? r.heim, gast = namen[r.gast] ?? r.gast
            return Spiel(id: "fdc-\(ligaID)-\(heim)-\(gast)", ligaID: ligaID, ligaName: ligaName, anstoss: r.anstoss,
                         heim: heim, gast: gast, toreHeim: r.toreHeim, toreGast: r.toreGast,
                         beendet: r.toreHeim != nil && r.toreGast != nil, spieltag: nil)
        }
    }

    /// Kürzel von football-data.co.uk, die sich nicht von selbst eindeutig zuordnen lassen
    nonisolated static let coUkKuerzel: [String: String] = [
        "Ath Madrid": "Atlético Madrid", "Ath Bilbao": "Athletic Bilbao", "Espanol": "Espanyol", "Paris SG": "Paris Saint-Germain",
        "Sp Lisbon": "Sporting CP", "Sp Braga": "SC Braga", "QPR": "Queens Park Rangers", "Peterboro": "Peterborough United",
        "Charleroi": "Sporting Charleroi", "Goteborg": "IFK Göteborg", "Buyuksehyr": "İstanbul Başakşehir",
        "Din. Bucuresti": "Dinamo Bukarest", "Dinamo Bucuresti": "Dinamo Bukarest", "M'gladbach": "Borussia Mönchengladbach", "Ein Frankfurt": "Eintracht Frankfurt",
        "Nott'm Forest": "Nottingham Forest", "Sheffield Weds": "Sheffield Wednesday", "Man United": "Manchester United",
        "Man City": "Manchester City"
    ]
}
