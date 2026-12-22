import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Eine Begegnung aus der Kreuztabelle: wer gegen wen – mit Ergebnis, falls schon gespielt (aber ohne Datum)
nonisolated struct Paarung: Codable, Hashable, Identifiable {
    /// Namen wie im Vereinsverzeichnis (falls zugeordnet), sonst wie auf Wikipedia
    let heim: String
    let gast: String
    let toreHeim: Int?
    let toreGast: Int?

    var id: String { heim + "|" + gast }
    var gespielt: Bool { toreHeim != nil && toreGast != nil }

    var ergebnis: String? {
        guard let toreHeim, let toreGast else { return nil }
        return "\(toreHeim):\(toreGast)"
    }

    /// Ergebnis aus Sicht eines Teams
    func ausgang(fuer team: String) -> Spiel.Ausgang? {
        guard let toreHeim, let toreGast else { return nil }
        let eigene = team == heim ? toreHeim : toreGast
        let fremde = team == heim ? toreGast : toreHeim
        if eigene > fremde { return .sieg }
        if eigene < fremde { return .niederlage }
        return .unentschieden
    }
}

/// Liest die Kreuztabelle einer deutschen Wikipedia-Saisonseite:
/// Heimmannschaft links, Gastmannschaft oben, in den Feldern das Ergebnis ("2:1") oder leer (":").
nonisolated enum Kreuztabelle {

    /// `kandidaten`: die Vereine der Liga – bei der Namenszuordnung werden sie zuerst berücksichtigt
    static func auslesen(_ text: String, abschnitt: String?, staffel: String?, land: String, kandidaten: [Verein] = [], verzeichnis: [Verein]) -> [Paarung] {
        var bereich = Substring(text)
        // Nur den Abschnitt bzw. die Staffel (z. B. "== Staffel Nord ==") betrachten
        for ueberschrift in [abschnitt, staffel.map { "Staffel " + $0 }].compactMap({ $0 }) {
            guard let start = bereich.range(of: #"\n==\s*"# + NSRegularExpression.escapedPattern(for: ueberschrift) + #"\s*=="#, options: .regularExpression) else { return [] }
            let rest = bereich[start.upperBound...]
            bereich = rest[..<(rest.range(of: #"\n==[^=]"#, options: .regularExpression)?.lowerBound ?? rest.endIndex)]
        }
        // Überschrift "Kreuztabelle", danach die erste Tabelle ({| … |})
        guard let kopf = bereich.range(of: #"=+\s*Kreuztabelle[^=\n]*=+"#, options: .regularExpression),
              let anfang = bereich[kopf.upperBound...].range(of: "{|"),
              let ende = bereich[anfang.upperBound...].range(of: "\n|}") else { return [] }
        let tabelle = bereich[anfang.lowerBound..<ende.lowerBound]

        // Jede Zeile der Tabelle beginnt mit "|-"; Kopfzeilen (mit "!") überspringen
        var teams: [String] = []
        var felder: [[String]] = []
        for zeile in tabelle.components(separatedBy: "\n|-").dropFirst() {
            var zellen: [String] = []
            for teil in zeile.split(separator: "\n") where teil.hasPrefix("|") && !teil.hasPrefix("|}") && !teil.hasPrefix("|+") {
                for roh in teil.dropFirst().components(separatedBy: "||") {
                    zellen.append(ohneAttribute(roh))
                }
            }
            // Nur Vereinszeilen (mit Link) – z. B. die Zeile „Stand: …“ am Ende auslassen
            guard zellen.count > 2, let erste = zellen.first, erste.contains("[[") else { continue }
            teams.append(vereinsname(erste, land: land, kandidaten: kandidaten, verzeichnis: verzeichnis))
            felder.append(Array(zellen.dropFirst()))
        }

        // Die Spalten haben dieselbe Reihenfolge wie die Zeilen
        var paarungen: [Paarung] = []
        for (i, reihe) in felder.enumerated() where reihe.count == teams.count {
            for (j, feld) in reihe.enumerated() where i != j {
                let tore = LigenAktualisierung.treffer(#"(\d+)\s*:\s*(\d+)"#, in: feld).first
                paarungen.append(Paarung(heim: teams[i], gast: teams[j],
                                         toreHeim: tore.flatMap { Int($0[0]) }, toreGast: tore.flatMap { $0.count > 1 ? Int($0[1]) : nil }))
            }
        }
        return paarungen
    }

    /// Entfernt Angaben wie `style="text-align: left;"|` vor dem eigentlichen Inhalt einer Zelle
    private static func ohneAttribute(_ zelle: String) -> String {
        if let strich = zelle.firstIndex(of: "|") {
            let vorne = zelle[..<strich]
            if vorne.contains("="), !vorne.contains("[["), !vorne.contains("{{") {
                return String(zelle[zelle.index(after: strich)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return zelle.trimmingCharacters(in: .whitespaces)
    }

    /// "[[Preußen Münster#Zweite Mannschaft|Preußen Münster II]]" → Name aus dem Vereinsverzeichnis
    private static func vereinsname(_ zelle: String, land: String, kandidaten: [Verein], verzeichnis: [Verein]) -> String {
        guard let link = LigenAktualisierung.treffer(#"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#, in: zelle).first else {
            return zelle
        }
        let artikel = link[0].components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
        let name = (link.count > 1 && !link[1].isEmpty ? link[1] : link[0]).trimmingCharacters(in: .whitespaces)
        // Zuerst unter den Vereinen der Liga suchen (z. B. „SG Dynamo Dresden II“ → „Dynamo Dresden II“)
        if let treffer = kandidaten.first(where: { $0.name == name }) ?? NamensAbgleich.verein(fuer: name, aus: kandidaten) {
            return treffer.name
        }
        // Sonst gleiche Zuordnung wie bei der Tabelle (Artikel bzw. Name)
        let zeile = TabellenZeile(rang: 0, name: name, artikel: artikel, siege: 0, unentschieden: 0, niederlagen: 0, tore: 0, gegentore: 0, abzug: 0)
        return zeile.verein(land: land, wiki: "de", aus: verzeichnis)?.name ?? name
    }
}
