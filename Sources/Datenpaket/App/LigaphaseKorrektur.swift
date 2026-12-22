import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Europapokale: Die Ergebnisse der Ligaphase bei OpenLigaDB werden von der Community gepflegt und sind
/// manchmal falsch. Die englische Wikipedia führt alle Ergebnisse in ihrer Tabellen-Vorlage
/// („|match_LUG_CZV=3–2“). Weicht ein Ergebnis ab, gilt Wikipedia – so stimmen Spiele und Tabelle.
nonisolated enum LigaphaseKorrektur {

    /// Wikipedia-Seite der Ligaphase je Europapokal
    static func seite(fuer pokalID: String) -> String? {
        switch pokalID {
        case "EU|Champions League": "{saison} UEFA Champions League league phase"
        case "EU|Europa League": "{saison} UEFA Europa League league phase"
        case "EU|Conference League": "{saison} UEFA Conference League league phase"
        default: nil
        }
    }

    /// Ergebnisse von der Wikipedia-Seite: Schlüssel „Heim|Gast“ (Namen aus dem Verzeichnis) → Tore
    @concurrent
    static func ergebnisse(_ text: String, kandidaten: [Verein]) async -> [String: (heim: Int, gast: Int)] {
        // Kürzel → Vereinsname: „|name_AJX ={{fbaicon|NED}} [[AFC Ajax|Ajax]]“
        var namen: [String: String] = [:]
        for teile in LigenAktualisierung.treffer(#"\|\s*name_(\w+)\s*=\s*(.+)"#, in: text) {
            guard teile.count == 2 else { continue }
            let roh = teile[1]
            // Erst der angezeigte Name, dann das Linkziel (z. B. „AFC Ajax“) – das erste, das zugeordnet werden kann
            let anzeige = FaktenDienst.bereinigt(roh).trimmingCharacters(in: .whitespaces)
            let ziel = LigenAktualisierung.treffer(#"\[\[([^\]|]+)"#, in: roh).first?.first ?? ""
            let verein = NamensAbgleich.verein(fuer: anzeige, aus: kandidaten) ?? NamensAbgleich.verein(fuer: ziel, aus: kandidaten)
            if let verein { namen[teile[0]] = verein.name }
        }
        var ergebnis: [String: (heim: Int, gast: Int)] = [:]
        for teile in LigenAktualisierung.treffer(#"\|\s*match_([A-Za-z0-9]+)_([A-Za-z0-9]+)\s*=\s*(\d+)\s*[–\-]\s*(\d+)"#, in: text) {
            guard teile.count == 4, let heim = namen[teile[0]], let gast = namen[teile[1]],
                  let h = Int(teile[2]), let g = Int(teile[3]) else { continue }
            ergebnis[heim + "|" + gast] = (h, g)
        }
        return ergebnis
    }

    /// Übernimmt die Wikipedia-Ergebnisse für Spiele der Ligaphase (nur, wo beide Teams zugeordnet sind)
    static func anwenden(_ spiele: [Spiel], ergebnisse: [String: (heim: Int, gast: Int)]) -> [Spiel] {
        guard !ergebnisse.isEmpty else { return spiele }
        return spiele.map { spiel in
            guard Ligaphase.istLigaphase(spiel), let richtig = ergebnisse[spiel.heim + "|" + spiel.gast],
                  spiel.toreHeim != richtig.heim || spiel.toreGast != richtig.gast || !spiel.beendet else { return spiel }
            return Spiel(id: spiel.id, ligaID: spiel.ligaID, ligaName: spiel.ligaName, anstoss: spiel.anstoss,
                         heim: spiel.heim, gast: spiel.gast, toreHeim: richtig.heim, toreGast: richtig.gast, beendet: true,
                         spieltag: spiel.spieltag, runde: spiel.runde, ort: spiel.ort, entscheidung: spiel.entscheidung)
        }
    }
}
