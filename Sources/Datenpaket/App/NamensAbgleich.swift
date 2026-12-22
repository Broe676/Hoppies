import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ordnet Mannschaftsnamen aus Spielplan-Diensten (z. B. "DSC Arminia Bielefeld", "FC Internazionale Milano")
/// den Vereinen im Verzeichnis zu ("Arminia Bielefeld", "Inter Mailand").
nonisolated enum NamensAbgleich {

    /// Häufige Zusätze, die für den Vergleich keine Rolle spielen
    private static let fuellwoerter: Set<String> = [
        "fc", "sv", "vfl", "vfb", "sc", "tsv", "fsv", "dsc", "bsc", "ssv", "spvgg", "tsg", "sg", "fk", "sk", "cf",
        "ud", "cd", "rcd", "ac", "as", "ssc", "afc", "e", "v", "ev", "club", "de", "futbol", "football", "calcio",
        "sport", "sportverein", "1", "the"
    ]

    /// Abkürzungen, die ausgeschrieben verglichen werden ("SF Eisbachtal" = "Sportfreunde Eisbachtal")
    private static let abkuerzungen: [String: String] = [
        "sf": "sportfreunde", "spfr": "sportfreunde", "sfr": "sportfreunde", "tura": "turnundrasensport"
    ]

    /// Zerlegt einen Namen in vergleichbare Wörter ("1. FC Köln" → ["koln"])
    static func woerter(_ name: String) -> Set<String> {
        let ohneAkzente = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
        return Set(ohneAkzente.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map { abkuerzungen[String($0)] ?? String($0) }
            .filter { !fuellwoerter.contains($0) && !($0.count >= 2 && $0.count <= 4 && $0.allSatisfy(\.isNumber)) })
    }

    /// Bester passender Verein aus einer Kandidatenliste – oder nil, wenn keiner überzeugend passt
    static func verein(fuer apiName: String, aus kandidaten: [Verein]) -> Verein? {
        let gesucht = woerter(apiName)
        guard !gesucht.isEmpty else { return nil }
        var bester: Verein?
        var besterWert = 0.0
        // Ein Beiname passt nur, wenn kein Verein mit genau diesem echten Namen dabei ist –
        // sonst würde z. B. „AS Monaco“ beim Beinamen „TSV 1860 Monaco“ landen statt bei der AS Monaco
        var beinameTreffer: Verein?
        for verein in kandidaten {
            for (nummer, name) in ([verein.name] + (verein.aliase ?? [])).enumerated() {
                let istBeiname = nummer > 0
                let vorhanden = woerter(name)
                guard !vorhanden.isEmpty else { continue }
                // Wörter gelten als gleich, wenn sie übereinstimmen oder ein Kürzel (3–4 Buchstaben) das andere Wort einleitet
                // ("lok" / "lokomotive"). Längere Wörter müssen genau passen – sonst würde „Viking“ zu „Víkingur“
                // und „Lille“ zu „Lillestrøm“
                let gemeinsam = gesucht.filter { g in
                    vorhanden.contains { v in
                        v == g || ((3...4).contains(min(v.count, g.count)) && (v.hasPrefix(g) || g.hasPrefix(v)))
                    }
                }.count
                if gemeinsam == gesucht.count && gemeinsam == vorhanden.count {
                    if !istBeiname { return verein }
                    beinameTreffer = beinameTreffer ?? verein
                    continue
                }
                var wert = Double(gemeinsam) / Double(gesucht.count + vorhanden.count - gemeinsam)
                // Ein Name steckt ganz im anderen: je mehr vom längeren Namen abgedeckt ist, desto besser
                // ("VSG Altglienicke" passt besser zu "VSG Altglienicke Berlin" als nur "Berlin")
                let kleiner = min(gesucht.count, vorhanden.count)
                if gemeinsam == kleiner {
                    wert = max(wert, 0.5 + 0.5 * Double(kleiner) / Double(max(gesucht.count, vorhanden.count)))
                }
                // Bei gleich gutem Treffer gewinnt der echte Name vor einem Beinamen
                if istBeiname { wert -= 0.001 }
                if wert > besterWert {
                    besterWert = wert
                    bester = verein
                }
            }
        }
        if let beinameTreffer { return beinameTreffer }
        return besterWert >= 0.5 ? bester : nil
    }

    /// Verein über markante Wörter (ab 5 Buchstaben). Seltene Wörter zählen mehr als häufige:
    /// „Concordia“ passt nur zu einem Verein, „Hamburg“ zu vielen – also gewinnt der Concordia-Verein.
    /// Nur ein eindeutig bester Treffer zählt.
    /// Zweite Mannschaften („B“, „II“, „U23“) passen nur zu zweiten Mannschaften – und umgekehrt.
    static func markantesWort(_ apiName: String, aus vereine: [Verein]) -> Verein? {
        let markant = woerter(apiName).filter { $0.count >= 5 && $0 != "sportfreunde" }
        guard !markant.isEmpty else { return nil }
        let liste = vereine.filter { mannschaftsZusatz($0.name) == mannschaftsZusatz(apiName) }
        let woerterJeVerein = liste.map { verein in ([verein.name] + (verein.aliase ?? [])).flatMap(woerter) }
        func passt(_ m: String, _ woerter: [String]) -> Bool {
            woerter.contains { $0.hasPrefix(m) || m.hasPrefix($0) && $0.count >= 5 }
        }
        // Wie viele Vereine enthalten das Wort?
        let haeufigkeit = Dictionary(uniqueKeysWithValues: markant.map { m in (m, woerterJeVerein.filter { passt(m, $0) }.count) })
        let werte = woerterJeVerein.map { woerter in
            markant.filter { passt($0, woerter) }.reduce(0.0) { $0 + 1.0 / Double(max(haeufigkeit[$1] ?? 1, 1)) }
        }
        guard let bester = werte.max(), bester > 0, werte.filter({ $0 == bester }).count == 1,
              let index = werte.firstIndex(of: bester) else { return nil }
        return liste[index]
    }

    /// Zusatz einer weiteren Mannschaft am Namensende („II“, „B“, „U23“) – nil bei der ersten Mannschaft
    static func mannschaftsZusatz(_ name: String) -> String? {
        guard let bereich = name.range(of: #"\s(II|III|B|C|U ?\d{2})$"#, options: .regularExpression) else { return nil }
        return name[bereich].replacingOccurrences(of: " ", with: "").uppercased()
    }
}
