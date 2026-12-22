import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// WM und EM. Gezeigt wird immer die kommende Ausgabe, sobald es dazu Spiele gibt (auch nur die Qualifikation) –
/// sonst die letzte. Neue Daten haben also automatisch Vorrang, ein App-Update ist dafür nicht nötig.
///
/// Quellen je Ausgabe:
/// - Hauptrunde: OpenLigaDB (vollständig, deutsche Namen) – sonst die Wikipedia-Gruppenseiten und die K.-o.-Seite
/// - Qualifikation (Europa): Wikipedia-Gruppenseiten und Play-offs
enum Turnier: String, CaseIterable {
    case wm, em

    var pokalID: String { self == .wm ? "INT|WM" : "INT|EM" }

    static func fuer(_ pokalID: String) -> Turnier? { allCases.first { $0.pokalID == pokalID } }

    /// Kurzname mit Jahr der gezeigten Ausgabe, z. B. „WM 2026“
    var anzeigeName: String { (self == .wm ? "WM" : "EM") + " " + String(jahr) }

    /// Jahr der zuletzt geladenen Ausgabe (gemerkt) – sonst die letzte vergangene
    var jahr: Int {
        let gemerkt = UserDefaults.standard.integer(forKey: "turnierJahr." + rawValue)
        return gemerkt > 0 ? gemerkt : letzteAusgabe
    }

    /// Letzte Ausgabe, deren Finale vorbei ist (WM 2026, 2030 … / EM 2024, 2028 …; Finale spätestens Ende Juli)
    var letzteAusgabe: Int {
        let kalender = Calendar(identifier: .gregorian)
        let heute = Date.now
        var jahr = kalender.component(.year, from: heute)
        if kalender.component(.month, from: heute) < 8 { jahr -= 1 }
        let basis = self == .wm ? 2026 : 2024
        return jahr - ((jahr - basis) % 4 + 4) % 4
    }

    // MARK: - Quellen

    /// Hauptrunde bei OpenLigaDB, z. B. „wm26/2026“, „em2024/2024“
    func openLigaDB(_ jahr: Int) -> String {
        self == .wm ? "wm\(jahr % 100)/\(jahr)" : "em\(jahr)/\(jahr)"
    }

    /// Gruppenbuchstaben (WM ab 2026: 12 Gruppen, EM: 6 Gruppen)
    private var gruppen: [String] { (self == .wm ? "ABCDEFGHIJKL" : "ABCDEF").map(String.init) }

    /// Wikipedia-Seiten der Hauptrunde mit fester Runde („Gruppe A“) – die K.-o.-Seite bringt ihre Runden selbst mit.
    /// Das Sechzehntelfinale (WM ab 2026) und das Finale stehen auf eigenen Seiten.
    func hauptSeiten(_ jahr: Int) -> [(titel: String, runde: String?)] {
        let name = self == .wm ? "\(jahr) FIFA World Cup" : "UEFA Euro \(jahr)"
        var seiten: [(titel: String, runde: String?)] = gruppen.map { ("\(name) Group \($0)", String(localized: "Gruppe \($0)")) }
        if self == .wm { seiten.append(("\(name) round of 32", String(localized: "Sechzehntelfinale"))) }
        seiten.append(("\(name) knockout stage", nil))
        seiten.append(("\(name) final", String(localized: "Finale")))
        return seiten
    }

    /// Wikipedia-Seiten der Qualifikation (Europa)
    func qualiSeiten(_ jahr: Int) -> [(titel: String, runde: String?)] {
        let name = self == .wm ? "\(jahr) FIFA World Cup qualification – UEFA" : "UEFA Euro \(jahr) qualifying"
        let playoffs = self == .wm ? "\(name) second round" : "\(name) play-offs"
        return "ABCDEFGHIJKL".map { buchstabe in let b = String(buchstabe); return ("\(name) Group \(b)", String(localized: "Gruppe \(b)")) } + [(playoffs, String(localized: "Play-offs"))]
    }

    /// Vorsilbe der Runden in der Qualifikation („Qualifikation – Gruppe A“)
    static var qualiPraefix: String { String(localized: "Qualifikation") + " – " }

    static func istQuali(_ spiel: Spiel) -> Bool { (spiel.runde ?? "").hasPrefix(qualiPraefix) }
    static func istGruppe(_ spiel: Spiel) -> Bool {
        let runde = (spiel.runde ?? "").replacingOccurrences(of: qualiPraefix, with: "")
        // Gespeicherte Runden können noch aus einer anderen Sprache stammen („Gruppe A“ vs. „Group A“)
        return runde.hasPrefix(String(localized: "Gruppe")) || runde.hasPrefix("Gruppe") || runde.hasPrefix("Group")
    }

    // MARK: - Laden

    /// Spiele der kommenden Ausgabe (falls es schon welche gibt), sonst der letzten
    @MainActor
    func spiele(pokal: Pokal) async -> [Spiel] {
        let letzte = letzteAusgabe
        let kommend = await ausgabe(letzte + 4, pokal: pokal)
        let gewaehlt: (Int, [Spiel]) = kommend.isEmpty ? (letzte, await ausgabe(letzte, pokal: pokal)) : (letzte + 4, kommend)
        if !gewaehlt.1.isEmpty { UserDefaults.standard.set(gewaehlt.0, forKey: "turnierJahr." + rawValue) }
        return gewaehlt.1
    }

    /// Alle Spiele einer Ausgabe: Hauptrunde und Qualifikation
    /// Hauptrunde: Wikipedia ist maßgeblich (OpenLigaDB wird von der Community gepflegt und enthält Fehler).
    /// OpenLigaDB füllt nur Runden auf, die bei Wikipedia fehlen – und nur mit Teams, die wirklich im Turnier spielen.
    @MainActor
    private func ausgabe(_ jahr: Int, pokal: Pokal) async -> [Spiel] {
        let wiki = await wikipedia(hauptSeiten(jahr), pokal: pokal)
        var openLigaDB = ((try? await SpielplanDienst.ladeOpenLigaDB(openLigaDB(jahr), ligaID: pokal.id, ligaName: pokal.name, kandidaten: [])) ?? [])
            .map { Self.mitNamen($0, heim: Nationalteams.vereinheitlicht($0.heim), gast: Nationalteams.vereinheitlicht($0.gast)) }
        if !openLigaDB.isEmpty { openLigaDB = rundenOrdnen(openLigaDB, wikipedia: wiki) }
        var haupt: [Spiel]
        if wiki.isEmpty {
            haupt = openLigaDB
        } else {
            let teams = Set(wiki.flatMap { [$0.heim, $0.gast] })
            let rundenBeiWikipedia = Set(wiki.compactMap(\.runde))
            let ergaenzung = openLigaDB.filter { spiel in
                !rundenBeiWikipedia.contains(spiel.runde ?? "") && teams.contains(spiel.heim) && teams.contains(spiel.gast)
            }
            haupt = wiki + ergaenzung
        }
        // Doppelte Spiele (gleiche Teams, gleiche Runde) nur einmal – das mit Ergebnis gewinnt
        var gesehen: [String: Int] = [:]
        var bereinigt: [Spiel] = []
        for spiel in haupt {
            let schluessel = "\(spiel.heim)|\(spiel.gast)|\(spiel.runde ?? "")"
            if let i = gesehen[schluessel] {
                if bereinigt[i].toreHeim == nil, spiel.toreHeim != nil { bereinigt[i] = spiel }
            } else {
                gesehen[schluessel] = bereinigt.count
                bereinigt.append(spiel)
            }
        }
        haupt = bereinigt
        let quali = await wikipedia(qualiSeiten(jahr), pokal: pokal).map { spiel in
            Self.mitRunde(spiel, Self.qualiPraefix + (spiel.runde ?? ""))
        }
        return (quali + haupt).sorted { $0.anstoss < $1.anstoss }
    }

    /// Spiele von Wikipedia-Seiten (fehlende Seiten werden übersprungen)
    @MainActor
    private func wikipedia(_ seiten: [(titel: String, runde: String?)], pokal: Pokal) async -> [Spiel] {
        var spiele: [Spiel] = []
        for seite in seiten {
            guard let text = await LigenAktualisierung.ladeSeite(wiki: "en", titel: seite.titel) else { continue }
            let neu = await WikipediaPokal.auswerten(text, pokal: pokal, kandidaten: [], standardRunde: seite.runde)
            spiele += neu.filter { s in !spiele.contains { $0.id == s.id } }
        }
        return spiele
    }

    /// OpenLigaDB-Runden aufräumen: WM-Gruppenphase steht dort nach Spieltagen („Gruppenphase 1“) –
    /// daraus werden die Gruppen („Gruppe A“). Im „Finale“ stecken zwei Spiele: das frühere ist das Spiel um Platz 3.
    private func rundenOrdnen(_ spiele: [Spiel], wikipedia wiki: [Spiel]) -> [Spiel] {
        var ergebnis = spiele
        // Spiel um Platz 3
        let finale = ergebnis.indices.filter { ergebnis[$0].runde == String(localized: "Finale") || ergebnis[$0].runde == "Finale" }
        if finale.count == 2, let frueher = finale.min(by: { ergebnis[$0].anstoss < ergebnis[$1].anstoss }) {
            ergebnis[frueher] = Self.mitRunde(ergebnis[frueher], String(localized: "Spiel um Platz 3"))
        }
        // Gruppen nach Spieltagen → Gruppen nach Buchstaben
        let spieltagGruppen = ergebnis.indices.filter { (ergebnis[$0].runde ?? "").hasPrefix("Gruppenphase") }
        guard !spieltagGruppen.isEmpty else { return ergebnis }
        let gruppen = Self.gruppenErkennen(spieltagGruppen.map { ergebnis[$0] })
        // Buchstaben von Wikipedia: welche Gruppe dort die meisten derselben Teams hat
        var buchstabeJeTeam: [String: String] = [:]
        for spiel in wiki where Turnier.istGruppe(spiel) {
            guard let runde = spiel.runde else { continue }
            buchstabeJeTeam[spiel.heim] = runde
            buchstabeJeTeam[spiel.gast] = runde
        }
        var vergeben = Set<String>()
        var rundeJeTeam: [String: String] = [:]
        // Gruppen nach erstem Anstoß ordnen – dient als Ersatz, falls Wikipedia nicht hilft
        let geordnet = gruppen.sorted { a, b in
            let ersterA = spieltagGruppen.map { ergebnis[$0] }.filter { a.contains($0.heim) }.map(\.anstoss).min() ?? .distantFuture
            let ersterB = spieltagGruppen.map { ergebnis[$0] }.filter { b.contains($0.heim) }.map(\.anstoss).min() ?? .distantFuture
            return ersterA < ersterB
        }
        for (nummer, teams) in geordnet.enumerated() {
            let stimmen = Dictionary(grouping: teams.compactMap { buchstabeJeTeam[$0] }, by: { $0 }).mapValues(\.count)
            let ausWiki = stimmen.filter { !vergeben.contains($0.key) }.max { $0.value < $1.value }?.key
            let ersatz = self.gruppen.indices.contains(nummer) ? String(localized: "Gruppe \(self.gruppen[nummer])") : String(localized: "Gruppenphase")
            let runde = ausWiki ?? ersatz
            vergeben.insert(runde)
            for team in teams { rundeJeTeam[team] = runde }
        }
        for i in spieltagGruppen {
            if let runde = rundeJeTeam[ergebnis[i].heim] { ergebnis[i] = Self.mitRunde(ergebnis[i], runde) }
        }
        return ergebnis
    }

    /// Gruppen aus den Spielen: Teams, die (direkt oder über andere) gegeneinander spielen, bilden eine Gruppe
    static func gruppenErkennen(_ spiele: [Spiel]) -> [Set<String>] {
        var gruppen: [Set<String>] = []
        for spiel in spiele {
            let beteiligt = gruppen.indices.filter { gruppen[$0].contains(spiel.heim) || gruppen[$0].contains(spiel.gast) }
            var neu: Set<String> = [spiel.heim, spiel.gast]
            for i in beteiligt { neu.formUnion(gruppen[i]) }
            for i in beteiligt.reversed() { gruppen.remove(at: i) }
            gruppen.append(neu)
        }
        return gruppen
    }

    static func mitNamen(_ spiel: Spiel, heim: String, gast: String) -> Spiel {
        Spiel(id: spiel.id, ligaID: spiel.ligaID, ligaName: spiel.ligaName, anstoss: spiel.anstoss, heim: heim, gast: gast,
              toreHeim: spiel.toreHeim, toreGast: spiel.toreGast, beendet: spiel.beendet, spieltag: spiel.spieltag,
              runde: spiel.runde, ort: spiel.ort, entscheidung: spiel.entscheidung)
    }

    static func mitRunde(_ spiel: Spiel, _ runde: String) -> Spiel {
        Spiel(id: spiel.id, ligaID: spiel.ligaID, ligaName: spiel.ligaName, anstoss: spiel.anstoss, heim: spiel.heim, gast: spiel.gast,
              toreHeim: spiel.toreHeim, toreGast: spiel.toreGast, beendet: spiel.beendet, spieltag: spiel.spieltag,
              runde: runde, ort: spiel.ort, entscheidung: spiel.entscheidung)
    }
}
