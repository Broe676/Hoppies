import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Europapokale (Champions League, Europa League, Conference League):
/// Tabelle der Ligaphase und Paarungen der K.-o.-Phase – berechnet aus den Ergebnissen im Spielplan.
enum Ligaphase {

    /// Spiele der Ligaphase: Runde heißt „1. Spieltag“, „2. Spieltag“ …
    /// `nonisolated`: reine Prüfung ohne Zustand – auch aus Hintergrund-Code aufrufbar (z. B. LigaphaseKorrektur)
    nonisolated static func istLigaphase(_ spiel: Spiel) -> Bool {
        (spiel.runde ?? "").localizedCaseInsensitiveContains("Spieltag")
    }

    // MARK: - Tabelle

    /// Tabelle wie bei der UEFA: Punkte, Tordifferenz, Tore, Auswärtstore, Siege, Auswärtssiege.
    /// `nurLigaphase: false` – alle übergebenen Spiele zählen (z. B. eine Gruppe bei WM, EM oder Nations League)
    static func tabelle(_ spiele: [Spiel], nurLigaphase: Bool = true) -> [TabellenZeile] {
        struct Stand {
            var s = 0, u = 0, n = 0, tore = 0, gegen = 0, auswaertsTore = 0, auswaertsSiege = 0
            var punkte: Int { s * 3 + u }
        }
        var staende: [String: Stand] = [:]
        for spiel in spiele where !nurLigaphase || istLigaphase(spiel) {
            // Alle Teams aufnehmen – auch wenn sie noch kein Spiel beendet haben
            for team in [spiel.heim, spiel.gast] where staende[team] == nil { staende[team] = Stand() }
            guard spiel.beendet, let h = spiel.toreHeim, let g = spiel.toreGast else { continue }
            staende[spiel.heim]?.tore += h
            staende[spiel.heim]?.gegen += g
            staende[spiel.gast]?.tore += g
            staende[spiel.gast]?.gegen += h
            staende[spiel.gast]?.auswaertsTore += g
            if h > g {
                staende[spiel.heim]?.s += 1
                staende[spiel.gast]?.n += 1
            } else if h < g {
                staende[spiel.gast]?.s += 1
                staende[spiel.gast]?.auswaertsSiege += 1
                staende[spiel.heim]?.n += 1
            } else {
                staende[spiel.heim]?.u += 1
                staende[spiel.gast]?.u += 1
            }
        }
        let sortiert = staende.sorted { a, b in
            let x = a.value, y = b.value
            let links = [x.punkte, x.tore - x.gegen, x.tore, x.auswaertsTore, x.s, x.auswaertsSiege]
            let rechts = [y.punkte, y.tore - y.gegen, y.tore, y.auswaertsTore, y.s, y.auswaertsSiege]
            // Größere Werte zuerst, bei Gleichstand alphabetisch
            return links != rechts ? rechts.lexicographicallyPrecedes(links) : a.key < b.key
        }
        return sortiert.enumerated().map { i, eintrag in
            let st = eintrag.value
            return TabellenZeile(rang: i + 1, name: eintrag.key, artikel: "", siege: st.s, unentschieden: st.u,
                                 niederlagen: st.n, tore: st.tore, gegentore: st.gegen, abzug: 0)
        }
    }

    /// Bereiche der Tabelle: Platz 1–8 Achtelfinale, 9–24 Play-offs, Rest ausgeschieden
    static let bereiche: [(titel: String, platz: ClosedRange<Int>)] = [
        (String(localized: "Platz 1–8: direkt im Achtelfinale"), 1...8),
        (String(localized: "Platz 9–24: K.-o.-Play-offs"), 9...24),
        (String(localized: "Ab Platz 25: ausgeschieden"), 25...99)
    ]

    // MARK: - K.-o.-Phase

    /// Eine Paarung mit Hin- und Rückspiel (Finale: nur ein Spiel)
    struct Paarung: Identifiable {
        let teamA: String
        let teamB: String
        var spiele: [Spiel]
        var id: String { teamA + "|" + teamB }

        /// Gesamtergebnis aus Sicht von Team A – nur, wenn alle Spiele beendet sind
        var gesamt: (a: Int, b: Int)? {
            guard !spiele.isEmpty, spiele.allSatisfy({ $0.beendet && $0.toreHeim != nil && $0.toreGast != nil }) else { return nil }
            var a = 0, b = 0
            for spiel in spiele {
                let (h, g) = (spiel.toreHeim ?? 0, spiel.toreGast ?? 0)
                if spiel.heim == teamA { a += h; b += g } else { a += g; b += h }
            }
            return (a, b)
        }
    }

    /// Eine Runde der K.-o.-Phase, z. B. „Achtelfinale“
    struct Runde: Identifiable {
        let name: String
        let paarungen: [Paarung]
        var id: String { name }
    }

    /// Runden in Spielreihenfolge; „Achtelfinale Hinspiele“ und „… Rückspiele“ werden zusammengefasst
    static func koRunden(_ spiele: [Spiel]) -> [Runde] {
        let ko = spiele.filter { !istLigaphase($0) }.sorted { $0.anstoss < $1.anstoss }
        var reihenfolge: [String] = []
        var paarungen: [String: [Paarung]] = [:]
        for spiel in ko {
            let name = rundenName(spiel.runde ?? "")
            if paarungen[name] == nil {
                reihenfolge.append(name)
                paarungen[name] = []
            }
            // Gleiche zwei Teams = dieselbe Paarung (Hin- und Rückspiel)
            if let i = paarungen[name]?.firstIndex(where: { Set([$0.teamA, $0.teamB]) == Set([spiel.heim, spiel.gast]) }) {
                paarungen[name]?[i].spiele.append(spiel)
            } else {
                paarungen[name]?.append(Paarung(teamA: spiel.heim, teamB: spiel.gast, spiele: [spiel]))
            }
        }
        return reihenfolge.map { Runde(name: $0, paarungen: paarungen[$0] ?? []) }
    }

    /// „Achtelfinale Hinspiele“ → „Achtelfinale“, „Playoffs“ → „Play-offs“
    static func rundenName(_ roh: String) -> String {
        var name = roh
        for zusatz in [" Hinspiele", " Rückspiele", " Hinspiel", " Rückspiel"] where name.hasSuffix(zusatz) {
            name = String(name.dropLast(zusatz.count))
        }
        if name.caseInsensitiveCompare("Playoffs") == .orderedSame { return String(localized: "Play-offs") }
        return name.isEmpty ? String(localized: "K.-o.-Runde") : name
    }
}
