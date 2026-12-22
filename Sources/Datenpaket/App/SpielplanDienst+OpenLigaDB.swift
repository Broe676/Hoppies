import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// OpenLigaDB: Spielpläne der deutschen Profiligen, einiger Amateurligen und Pokale –
/// dazu die wöchentliche Suche nach neuen passenden Ligen.
extension SpielplanDienst {
    // MARK: - OpenLigaDB: neue Ligen automatisch finden

    nonisolated struct OLLiga: Decodable {
        struct Sport: Decodable { let sportId: Int }
        let leagueName: String
        let leagueShortcut: String
        let leagueSeason: String
        let sport: Sport?
    }

    /// Sucht einmal pro Woche bei OpenLigaDB nach Ligen, die zu Ligen der App passen (z. B. neue Regional-/Oberligen).
    /// Übernommen wird eine Liga nur, wenn mindestens 70 % ihrer Teams Vereine dieser Liga sind
    /// und mindestens 60 % der Spiele vorhanden sind – Test- und Spaßligen fallen so heraus.
    func openLigaDBEntdecken() async {
        guard !Datenpaket.aktiv else { return }
        let schluessel = "openLigaDBEntdecktAm"
        if let zuletzt = UserDefaults.standard.object(forKey: schluessel) as? Date, Date.now.timeIntervalSince(zuletzt) < 7 * 24 * 60 * 60 { return }
        guard let url = URL(string: Fernsteuerung.adresse(.openLigaDB) + "/getavailableleagues"),
              let daten = try? await Self.abrufen(url),
              let alle = try? JSONDecoder().decode([OLLiga].self, from: daten) else { return }
        UserDefaults.standard.set(Date.now, forKey: schluessel)
        let saison = String(Saison.aktuell.startJahr)
        let kandidaten = alle.filter { ($0.sport?.sportId ?? 1) == 1 && $0.leagueSeason == saison }

        var neu = entdeckt
        // Pokale: Passt das erwartete Kürzel der Saison nicht mehr (OpenLigaDB benennt um), ein passendes suchen
        for pokal in Pokal.alle {
            guard let erwartet = pokal.aktuellesKuerzel?.lowercased() else { continue }
            // Gibt es das erwartete Kürzel in dieser Saison, bleibt es – egal wie OpenLigaDB die Liga nennt
            // (sonst wurde aus „ffb1“ = 1. Frauen-Bundesliga die 2. Frauen-Bundesliga „ffb2“)
            if kandidaten.contains(where: { $0.leagueShortcut.lowercased() == erwartet }) {
                neu[pokal.id] = nil
                continue
            }
            let buchstaben = String(erwartet.prefix { $0.isLetter })
            let passend = kandidaten.filter {
                $0.leagueShortcut.lowercased().hasPrefix(buchstaben) && Self.namensAehnlichkeit($0.leagueName, pokal.name) >= 0.3
            }
            if passend.isEmpty || passend.contains(where: { $0.leagueShortcut.lowercased() == erwartet }) {
                neu[pokal.id] = nil
            } else {
                neu[pokal.id] = passend.first?.leagueShortcut
            }
        }
        for liga in Ligenverzeichnis.laender.flatMap(\.ligen) where Self.quellen[liga.id] == nil && liga.vereine.count >= 6 {
            // Nur Ligen mit ähnlichem Namen genauer prüfen (die besten drei)
            let passend = kandidaten
                .map { ($0, Self.namensAehnlichkeit($0.leagueName, liga.name)) }
                .filter { $0.1 >= 0.5 }
                .sorted { $0.1 > $1.1 }
                .prefix(3)
            var beste: (kuerzel: String, spiele: Int)?
            for (kandidat, _) in passend {
                guard let spiele = try? await Self.ladeOpenLigaDB(kandidat.leagueShortcut, ligaID: liga.id, ligaName: liga.name,
                                                                  kandidaten: Self.kandidaten(fuer: liga.id)) else { continue }
                let teams = Set(spiele.flatMap { [$0.heim, $0.gast] })
                let vereine = Set(liga.vereine.map(\.name))
                let erwartet = liga.vereine.count * (liga.vereine.count - 1)
                let treffer = Double(teams.intersection(vereine).count) / Double(max(teams.count, 1))
                // Bereits gespielte Partien müssen überwiegend ein Ergebnis haben (sonst ist die Liga nicht gepflegt)
                let vergangen = spiele.filter { $0.anstoss < .now.addingTimeInterval(-3 * 60 * 60) }
                let mitErgebnis = Double(vergangen.filter(\.beendet).count) / Double(max(vergangen.count, 1))
                guard treffer >= 0.7, Double(spiele.count) >= 0.6 * Double(erwartet), mitErgebnis >= 0.7 else { continue }
                if spiele.count > (beste?.spiele ?? 0) { beste = (kandidat.leagueShortcut, spiele.count) }
                try? await Task.sleep(for: .milliseconds(300))
            }
            if let beste { neu[liga.id] = beste.kuerzel } else { neu[liga.id] = nil }
        }
        entdeckt = neu
        UserDefaults.standard.set(neu, forKey: "openLigaDBEntdeckt")
    }

    /// Ähnlichkeit zweier Liganamen (0…1) – berücksichtigt Schreibweisen wie „Oberliga Hessen“ = „Hessenliga“
    static func namensAehnlichkeit(_ a: String, _ b: String) -> Double {
        func woerter(_ text: String) -> Set<String> {
            var t = text.lowercased()
                .replacingOccurrences(of: "fußball-", with: "")
                .replacingOccurrences(of: #"\d{4}(/\d{2,4})?"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"[^a-zäöüß0-9]+"#, with: " ", options: .regularExpression)
            // Ligen, die sich anders nennen als „Oberliga …“
            for (kurz, lang) in ["hessenliga": "oberliga hessen", "bayernliga": "oberliga bayern", "bremen liga": "oberliga bremen",
                                 "mittelrheinliga": "oberliga mittelrhein", "thüringenliga": "oberliga thüringen"] {
                t = t.replacingOccurrences(of: kurz, with: lang)
            }
            return Set(t.split(separator: " ").map(String.init).filter { !["nofv", "herren", "der", "die"].contains($0) })
        }
        let x = woerter(a), y = woerter(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }

    // MARK: - OpenLigaDB

    nonisolated struct OLMatch: Decodable {
        struct Team: Decodable { let teamName: String }
        struct Ergebnis: Decodable { let pointsTeam1: Int; let pointsTeam2: Int; let resultTypeID: Int }
        struct Gruppe: Decodable { let groupOrderID: Int?; let groupName: String? }
        let matchID: Int
        let matchDateTimeUTC: String
        let team1: Team
        let team2: Team
        let matchIsFinished: Bool
        let matchResults: [Ergebnis]
        let group: Gruppe?
    }

    static func ladeOpenLigaDB(_ kuerzel: String, ligaID: String, ligaName: String, kandidaten: [Verein]) async throws -> [Spiel] {
        guard let url = URL(string: Fernsteuerung.adresse(.openLigaDB) + "/getmatchdata/\(kuerzel.contains("/") ? kuerzel : "\(kuerzel)/\(Saison.aktuell.startJahr)")") else { throw URLError(.badURL) }
        let daten = try await abrufen(url)
        let istPokal = Pokal.mitID(ligaID) != nil
        // Auswerten im Hintergrund
        return try await Hintergrund.ausfuehren { () -> Result<[Spiel], Error> in
            Result { try JSONDecoder().decode([OLMatch].self, from: daten) }
                .map { spieleAuswerten($0, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten, istPokal: istPokal) }
        }.get()
    }

    /// Wandelt die OpenLigaDB-Spiele in Spiele der App um
    nonisolated private static func spieleAuswerten(_ spiele: [OLMatch], ligaID: String, ligaName: String, kandidaten: [Verein], istPokal: Bool) -> [Spiel] {
        spiele.compactMap { m in
            guard let datum = datumAusISO(m.matchDateTimeUTC) else { return nil }
            // Ergebnis: nach Verlängerung (Typ 4), sonst Endergebnis (Typ 2), sonst das zuletzt gemeldete (Zwischenstand)
            let verlaengerung = m.matchResults.first { $0.resultTypeID == 4 }
            let ergebnis = verlaengerung ?? m.matchResults.first { $0.resultTypeID == 2 } ?? m.matchResults.last
            // Elfmeterschießen (Typ 5) zählt bei OpenLigaDB den Stand nach Verlängerung mit: 3:5 nach 1:1 = 2:4 i. E.
            let elfmeter = m.matchResults.first { $0.resultTypeID == 5 }.map { e in
                (heim: e.pointsTeam1 - (ergebnis?.pointsTeam1 ?? 0), gast: e.pointsTeam2 - (ergebnis?.pointsTeam2 ?? 0))
            }
            return Spiel(id: "ol-\(m.matchID)", ligaID: ligaID, ligaName: ligaName, anstoss: datum,
                         heim: name(m.team1.teamName, kandidaten, pokal: istPokal), gast: name(m.team2.teamName, kandidaten, pokal: istPokal),
                         toreHeim: ergebnis?.pointsTeam1, toreGast: ergebnis?.pointsTeam2,
                         beendet: m.matchIsFinished, spieltag: m.group?.groupOrderID,
                         // „1.Spieltag“ und „1. Spieltag“ einheitlich schreiben
                         runde: istPokal
                            ? m.group?.groupName?.replacingOccurrences(of: #"^(\d+)\.\s*"#, with: "$1. ", options: .regularExpression)
                            : nil,
                         entscheidung: Spiel.entscheidungText(verlaengerung: verlaengerung != nil, elfmeter: elfmeter))
        }
    }
}
