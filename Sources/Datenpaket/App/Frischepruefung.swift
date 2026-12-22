import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Frischeprüfung: Für eine Liga liegen Spielpläne aus mehreren Quellen vor – welche ist die aktuellste?
///
/// 1. Grundlage wird die Quelle mit Terminen, deren letztes Ergebnis am neuesten ist
///    (bei höchstens einem Tag Unterschied bleibt die Hauptquelle – sie hat meist die besten Namen und Runden).
/// 2. Fehlende Ergebnisse der Grundlage werden aus den anderen Quellen ergänzt (auch aus reinen Ergebnis-Quellen).
/// 3. Spiele, die in der Grundlage ganz fehlen, kommen aus den anderen Quellen dazu – nur, wenn beide Teams sicher
///    zugeordnet werden können (sonst entstünden doppelte Spiele mit anders geschriebenen Namen).
/// 4. Weichen kommende Anstoßzeiten zwischen den Quellen ab, wird das für den Prüfbericht gezählt.
nonisolated enum Frischepruefung {

    struct Liste {
        /// Kennung der Quelle wie im Quellen-Wächter, z. B. "openLigaDB"
        let quelle: String
        let spiele: [Spiel]
        /// Nur Ergebnisse, keine vollständigen kommenden Termine (football-data.co.uk)
        var nurErgebnisse = false
    }

    struct Ergebnis {
        let spiele: [Spiel]
        /// Quelle der Grundlage
        let quelle: String
        /// Zusätzlich genutzte Quellen (für Ergebnisse oder fehlende Spiele)
        let ergaenzt: [String]
        /// Kommende Spiele, deren Termin sich zwischen den Quellen um mehr als eine Stunde unterscheidet
        let abweichendeTermine: Int
        /// Vergangene Spiele (älter als 3 Tage) ohne Ergebnis – deutet auf eine hängende Quelle hin
        let ohneErgebnis: Int
    }

    /// Neuestes Ergebnis einer Liste
    static func letztesErgebnis(_ spiele: [Spiel]) -> Date? {
        spiele.filter(\.beendet).map(\.anstoss).max()
    }

    /// Spiele ohne Ergebnis, die NACH dem letzten bekannten Ergebnis lagen und schon über 3 Tage her sind.
    /// Abgesagte Spiele mitten in der Saison (stehen oft noch am alten Datum) zählen so nicht mit –
    /// nur wenn die neuesten Spiele kein Ergebnis haben, hängt die Quelle wirklich hinterher.
    static func ohneErgebnis(_ spiele: [Spiel], jetzt: Date = .now) -> Int {
        let letztes = letztesErgebnis(spiele) ?? .distantPast
        return spiele.filter { !$0.beendet && $0.anstoss > letztes && $0.anstoss < jetzt.addingTimeInterval(-3 * 24 * 3600) }.count
    }

    /// `listen[0]` ist die Hauptquelle der Liga
    static func zusammenfuehren(_ listen: [Liste], jetzt: Date = .now) -> Ergebnis? {
        let mitDaten = listen.filter { !$0.spiele.isEmpty }
        guard !mitDaten.isEmpty else { return nil }
        // 1. Grundlage wählen – bevorzugt Quellen mit vollständigen Terminen
        let terminQuellen = mitDaten.filter { !$0.nurErgebnisse }
        let auswahl = terminQuellen.isEmpty ? mitDaten : terminQuellen
        var basis = auswahl[0]
        for kandidat in auswahl.dropFirst() {
            let a = letztesErgebnis(basis.spiele) ?? .distantPast
            let b = letztesErgebnis(kandidat.spiele) ?? .distantPast
            // Deutlich aktueller (mehr als ein Tag) oder gleich aktuell mit weniger offenen Altspielen
            if b.timeIntervalSince(a) > 24 * 3600
                || (abs(b.timeIntervalSince(a)) <= 24 * 3600 && ohneErgebnis(kandidat.spiele, jetzt: jetzt) + 2 < ohneErgebnis(basis.spiele, jetzt: jetzt)) {
                basis = kandidat
            }
        }

        var spiele = basis.spiele
        var ergaenzt: Set<String> = []
        var abweichend = 0
        let teams = Set(spiele.flatMap { [$0.heim, $0.gast] })
        let teamWoerter = teams.map { ($0, NamensAbgleich.woerter($0)) }

        /// Name eines Teams aus einer anderen Quelle → Name in der Grundlage (oder nil)
        var zuordnung: [String: String?] = [:]
        func team(_ name: String) -> String? {
            if teams.contains(name) { return name }
            if let bekannt = zuordnung[name] { return bekannt }
            let gesucht = NamensAbgleich.woerter(name)
            var bester: String?
            var besterWert = 0.0
            for (kandidat, woerter) in teamWoerter where !woerter.isEmpty && !gesucht.isEmpty {
                let gemeinsam = Double(gesucht.intersection(woerter).count)
                guard gemeinsam > 0 else { continue }
                var wert = gemeinsam / Double(gesucht.union(woerter).count)
                if gemeinsam == Double(min(gesucht.count, woerter.count)) { wert = max(wert, 0.6) }
                if wert > besterWert { besterWert = wert; bester = kandidat }
            }
            let treffer = besterWert >= 0.5 ? bester : nil
            zuordnung[name] = treffer
            return treffer
        }

        // Spiele der Grundlage nach Paarung
        var index: [String: [Int]] = [:]
        for (i, spiel) in spiele.enumerated() { index[spiel.heim + "|" + spiel.gast, default: []].append(i) }

        // Eine Quelle gilt als aktuell, wenn ihr letztes Ergebnis höchstens 7 Tage älter ist als das der Grundlage.
        // Nur aktuelle Quellen dürfen Spiele ergänzen und Termine vergleichen – veraltete (z. B. openfootball)
        // haben noch die ursprünglichen Termine verlegter Spiele und würden sonst Doppelte erzeugen.
        let basisStand = letztesErgebnis(basis.spiele) ?? .distantPast
        func aktuell(_ liste: Liste) -> Bool {
            guard let stand = letztesErgebnis(liste.spiele) else { return basisStand == .distantPast }
            return stand > basisStand.addingTimeInterval(-7 * 24 * 3600)
        }
        /// Spielt eines der Teams in der Grundlage schon innerhalb von 3 Tagen? Dann ist es kein fehlendes Spiel.
        func teamBelegt(_ heim: String, _ gast: String, _ datum: Date) -> Bool {
            spiele.contains { s in
                abs(s.anstoss.timeIntervalSince(datum)) < 3 * 24 * 3600
                    && (s.heim == heim || s.gast == heim || s.heim == gast || s.gast == gast)
            }
        }

        // Gibt es in der Grundlage jede Paarung (Heim gegen Gast) nur einmal, ist es eine normale Liga mit Hin- und
        // Rückspiel: Eine vorhandene Paarung wird dann nie ein zweites Mal übernommen – auch nicht, wenn eine andere
        // Quelle noch den alten Termin eines abgesagten und neu angesetzten Spiels hat (oft Monate auseinander).
        // Nur Ligen, in denen sich Teams öfter treffen (z. B. Schottland, Österreich), prüfen den Abstand.
        let mehrfachDuelle = index.values.contains { $0.count > 1 }

        for andere in mitDaten where andere.quelle != basis.quelle {
            let istAktuell = aktuell(andere)
            for spiel in andere.spiele {
                guard let heim = team(spiel.heim), let gast = team(spiel.gast), heim != gast else { continue }
                // Gleiches Spiel: gleiche Paarung, höchstens 10 Tage auseinander (verlegte Spiele) – bei
                // Ligen mit mehreren Duellen derselben Teams das zeitlich nächste
                let passend = (index[heim + "|" + gast] ?? [])
                    .filter { abs(spiele[$0].anstoss.timeIntervalSince(spiel.anstoss)) < 10 * 24 * 3600 }
                    .min { abs(spiele[$0].anstoss.timeIntervalSince(spiel.anstoss)) < abs(spiele[$1].anstoss.timeIntervalSince(spiel.anstoss)) }
                if let i = passend {
                    let vorhanden = spiele[i]
                    // 2. Ergebnis ergänzen
                    if !vorhanden.beendet, spiel.beendet, let th = spiel.toreHeim, let tg = spiel.toreGast {
                        spiele[i] = Spiel(id: vorhanden.id, ligaID: vorhanden.ligaID, ligaName: vorhanden.ligaName,
                                          anstoss: vorhanden.anstoss, heim: vorhanden.heim, gast: vorhanden.gast,
                                          toreHeim: th, toreGast: tg, beendet: true, spieltag: vorhanden.spieltag,
                                          runde: vorhanden.runde, ort: vorhanden.ort, entscheidung: vorhanden.entscheidung ?? spiel.entscheidung)
                        ergaenzt.insert(andere.quelle)
                    }
                    // 4. Abweichende kommende Termine zählen
                    if istAktuell, !andere.nurErgebnisse, !vorhanden.beendet, vorhanden.anstoss > jetzt,
                       abs(vorhanden.anstoss.timeIntervalSince(spiel.anstoss)) > 3600 {
                        abweichend += 1
                    }
                } else if istAktuell, !teamBelegt(heim, gast, spiel.anstoss),
                          mehrfachDuelle || index[heim + "|" + gast] == nil,
                          !(index[heim + "|" + gast] ?? []).contains(where: { abs(spiele[$0].anstoss.timeIntervalSince(spiel.anstoss)) < 45 * 24 * 3600 }),
                          !andere.nurErgebnisse || spiel.anstoss > jetzt.addingTimeInterval(-14 * 24 * 3600) {
                    // (Gibt es die Paarung in der Grundlage wenige Wochen daneben, ist es ein verlegtes Spiel – nicht doppelt aufnehmen)
                    // 3. Fehlendes Spiel übernehmen (mit den Namen der Grundlage)
                    let neu = Spiel(id: spiel.id, ligaID: spiel.ligaID, ligaName: spiel.ligaName, anstoss: spiel.anstoss,
                                    heim: heim, gast: gast, toreHeim: spiel.toreHeim, toreGast: spiel.toreGast,
                                    beendet: spiel.beendet, spieltag: spiel.spieltag, runde: spiel.runde, ort: spiel.ort,
                                    entscheidung: spiel.entscheidung)
                    index[heim + "|" + gast, default: []].append(spiele.count)
                    spiele.append(neu)
                    ergaenzt.insert(andere.quelle)
                }
            }
        }
        spiele.sort { $0.anstoss < $1.anstoss }
        return Ergebnis(spiele: spiele, quelle: basis.quelle, ergaenzt: ergaenzt.sorted(),
                        abweichendeTermine: abweichend, ohneErgebnis: ohneErgebnis(spiele, jetzt: jetzt))
    }
}
