import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Prüfbericht des GitHub-Datenpakets: Für jede Liga und jeden Pokal steht dort, woher die Spiele kommen,
/// wie aktuell sie sind und ob etwas auffällt. Liegt als „bericht.json“ in der ZIP und daneben auf der GitHub-Seite.
/// Die App macht aus Warnungen und Fehlern Hinweise unter Einstellungen → Benachrichtigungen (rote Zahl am Tab).
nonisolated struct Pruefbericht: Codable {

    enum Status: String, Codable {
        /// Alles in Ordnung
        case ok
        /// Daten sind da, aber etwas fällt auf (Quelle hängt hinterher, Termine widersprechen sich)
        case warnung
        /// Diesmal keine Daten – das Paket enthält den Stand vom letzten erfolgreichen Lauf
        case fehler
        /// Für diesen Wettbewerb gibt es keine freie Spielplan-Quelle (nur Tabelle) – kein Fehler
        case ohneSpielplan
    }

    struct Eintrag: Codable, Identifiable {
        /// Liga- oder Pokal-ID, z. B. "DE|Bundesliga"
        let id: String
        let quelle: String?
        let ergaenzt: [String]
        let spiele: Int
        let beendet: Int
        let letztesErgebnis: Date?
        let naechstesSpiel: Date?
        let ohneErgebnis: Int
        let abweichendeTermine: Int
        let status: Status
        let hinweis: String?

        var name: String { id.components(separatedBy: "|").last ?? id }
    }

    struct QuellenStand: Codable {
        let name: String
        let erfolge: Int
        let fehlschlaege: Int
    }

    var version = 1
    let erstellt: Date
    var eintraege: [Eintrag]
    var quellen: [QuellenStand]

    var fehler: [Eintrag] { eintraege.filter { $0.status == .fehler } }
    var warnungen: [Eintrag] { eintraege.filter { $0.status == .warnung } }

    static let dateiname = "bericht.json"

    static var kodierer: JSONEncoder {
        let k = JSONEncoder()
        k.dateEncodingStrategy = .iso8601
        k.outputFormatting = [.prettyPrinted, .sortedKeys]
        return k
    }

    static var dekodierer: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Fehlende Ergebnisse, die älter als so viele Tage sind, gelten nur noch als Info (keine Warnung)
    static let altlastTage: Double = 14

    /// Bewertet eine Liga nach dem Abgleich
    static func eintrag(id: String, ergebnis: Frischepruefung.Ergebnis?, vorherigeSpiele: Int, jetzt: Date = .now) -> Eintrag {
        guard let ergebnis, !ergebnis.spiele.isEmpty else {
            // Pokale im Kalenderjahr (Norwegen, USA, Japan …): Nach dem Jahreswechsel gibt es die Seite der neuen
            // Ausgabe oft erst im Frühjahr. Das ist kein Ausfall – der Stand der letzten Ausgabe bleibt, nur eine Info.
            let imKalenderjahr = Pokal.mitID(id)?.wikiMuster?.contains("{jahr}") ?? false
            if vorherigeSpiele > 0, imKalenderjahr, Calendar.current.component(.month, from: jetzt) <= 4 {
                return Eintrag(id: id, quelle: nil, ergaenzt: [], spiele: vorherigeSpiele, beendet: 0, letztesErgebnis: nil,
                               naechstesSpiel: nil, ohneErgebnis: 0, abweichendeTermine: 0, status: .ok,
                               hinweis: "Info: Die neue Ausgabe ist noch nicht angelegt – es gilt der Stand der letzten Ausgabe.")
            }
            let status: Status = vorherigeSpiele > 0 ? .fehler : .ohneSpielplan
            return Eintrag(id: id, quelle: nil, ergaenzt: [], spiele: vorherigeSpiele, beendet: 0, letztesErgebnis: nil,
                           naechstesSpiel: nil, ohneErgebnis: 0, abweichendeTermine: 0, status: status,
                           hinweis: status == .fehler ? "Keine Quelle hat diesmal Spiele geliefert – es gilt der letzte Stand." : nil)
        }
        let spiele = ergebnis.spiele
        var hinweise: [String] = []
        var info: [String] = []
        // Hängt hinterher: mehrere Spiele seit über 3 Tagen ohne Ergebnis.
        // Liegt selbst das neueste dieser Spiele schon über zwei Wochen zurück (z. B. Play-offs am Saisonende,
        // die die Quelle nie nachgetragen hat), ist das kein Ausfall mehr – dann nur eine Info statt einer Warnung.
        if ergebnis.ohneErgebnis >= 3 {
            let letztes = Frischepruefung.letztesErgebnis(spiele) ?? .distantPast
            let neuestesOffenes = spiele
                .filter { !$0.beendet && $0.anstoss > letztes && $0.anstoss < jetzt.addingTimeInterval(-3 * 24 * 3600) }
                .map(\.anstoss).max()
            if let neuestesOffenes, jetzt.timeIntervalSince(neuestesOffenes) > altlastTage * 24 * 3600 {
                info.append("Info: \(ergebnis.ohneErgebnis) ältere Spiele (über \(Int(altlastTage)) Tage her) haben kein Ergebnis – die Quelle hat sie nicht nachgetragen.")
            } else {
                hinweise.append("Die letzten \(ergebnis.ohneErgebnis) Spiele haben seit über 3 Tagen kein Ergebnis – die Quellen hängen hinterher.")
            }
        }
        // Deutlich weniger Spiele als beim letzten Mal
        if vorherigeSpiele >= 20, spiele.count < vorherigeSpiele / 2 {
            hinweise.append("Nur noch \(spiele.count) statt \(vorherigeSpiele) Spiele – die Quelle liefert unvollständig.")
        }
        // Abweichende Termine sind nur eine Information (die aktuellste Quelle gilt ohnehin) – keine Warnung
        if ergebnis.abweichendeTermine >= 3 {
            info.append("Info: \(ergebnis.abweichendeTermine) kommende Termine weichen zwischen den Quellen ab (es gilt \(ergebnis.quelle)).")
        }
        let text = (hinweise + info).joined(separator: " ")
        return Eintrag(id: id, quelle: ergebnis.quelle, ergaenzt: ergebnis.ergaenzt, spiele: spiele.count,
                       beendet: spiele.filter(\.beendet).count, letztesErgebnis: Frischepruefung.letztesErgebnis(spiele),
                       naechstesSpiel: spiele.filter { !$0.beendet && $0.anstoss > jetzt }.map(\.anstoss).min(),
                       ohneErgebnis: ergebnis.ohneErgebnis, abweichendeTermine: ergebnis.abweichendeTermine,
                       status: hinweise.isEmpty ? .ok : .warnung, hinweis: text.isEmpty ? nil : text)
    }
}

// MARK: - Sammeln während des Abgleichs (GitHub-Generator)

/// Sammelt die Einträge während des Abgleichs – nur im GitHub-Generator aktiv
@MainActor
final class PruefberichtSammler {
    static let shared = PruefberichtSammler()
    private(set) var eintraege: [String: Pruefbericht.Eintrag] = [:]
    var aktiv = false

    func merken(_ eintrag: Pruefbericht.Eintrag) {
        guard aktiv else { return }
        eintraege[eintrag.id] = eintrag
    }

    func bericht(quellen: [Pruefbericht.QuellenStand]) -> Pruefbericht {
        Pruefbericht(erstellt: .now, eintraege: eintraege.values.sorted { $0.id < $1.id }, quellen: quellen)
    }
}

// MARK: - Auswerten in der App

extension Pruefbericht {
    /// Kennungen der Hinweise aus dem Bericht beginnen mit „datenpaket|bericht|“ – so erscheinen sie auch beim GitHub-Import
    private static let praefix = "datenpaket|bericht|"

    /// Höchstens so viele einzelne Hinweise – sonst ein Sammelhinweis
    private static let hoechstensEinzeln = 8

    /// Bericht nach dem Import in Hinweise umsetzen: neue Probleme melden, behobene entfernen
    @MainActor
    func hinweiseAktualisieren() {
        let meldungen = Systemmeldungen.shared
        let probleme = (fehler + warnungen).sorted { ($0.status == .fehler ? 0 : 1, $0.id) < ($1.status == .fehler ? 0 : 1, $1.id) }
        var aktuelle: Set<String> = []
        if probleme.count > Self.hoechstensEinzeln {
            let id = Self.praefix + "sammel"
            aktuelle.insert(id)
            let namen = probleme.prefix(Self.hoechstensEinzeln).map(\.name).joined(separator: ", ")
            meldungen.melden(id, bereich: String(localized: "Spielpläne"),
                             text: String(localized: "Bei \(probleme.count) Wettbewerben ist der Spielplan nicht aktuell oder unvollständig, z. B. \(namen). Die Übersicht steht im Prüfbericht auf der GitHub-Seite."))
        } else {
            for eintrag in probleme {
                let id = Self.praefix + eintrag.id
                aktuelle.insert(id)
                let text = eintrag.status == .fehler
                    ? String(localized: "\(eintrag.name): Keine Quelle hat zuletzt Spiele geliefert – es gilt der letzte bekannte Stand.")
                    : String(localized: "\(eintrag.name): \(eintrag.hinweis ?? "Spielplan prüfen.")")
                meldungen.melden(id, bereich: String(localized: "Spielpläne"), text: text)
            }
        }
        // Behobene Probleme verschwinden
        for meldung in meldungen.meldungen where meldung.id.hasPrefix(Self.praefix) && !aktuelle.contains(meldung.id) {
            meldungen.erledigt(meldung.id)
        }
    }
}
