import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(MapKit)
import MapKit
#endif

/// Wo findet ein Spiel statt? Zuerst das Stadion des Heimvereins aus dem Verzeichnis,
/// sonst der Spielort laut Quelle (FuPa/Wikipedia), dessen Position einmalig über Apple Karten gesucht und gemerkt wird.
/// So erscheinen bei „Spiele in der Nähe“ auch Pokalspiele bei kleinen Amateurvereinen.
enum Spielort {

    private static let dateiURL = URL.applicationSupportDirectory.appending(path: "Spielorte.json")

    /// Gemerkte Positionen (Spielort-Text → [Breite, Länge]); leere Liste = nicht gefunden
    private static var gemerkt: [String: [Double]] = {
        guard let daten = try? Data(contentsOf: dateiURL) else { return [:] }
        return (try? JSONDecoder().decode([String: [Double]].self, from: daten)) ?? [:]
    }()

    /// Nach dem Import des GitHub-Datenpakets: gemerkte Positionen neu lesen
    static func neuEinlesen() {
        guard let daten = try? Data(contentsOf: dateiURL),
              let neu = try? JSONDecoder().decode([String: [Double]].self, from: daten) else { return }
        gemerkt = neu
    }

    private static func speichern() {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        if let daten = try? JSONEncoder().encode(gemerkt) { try? daten.write(to: dateiURL, options: .atomic) }
    }

    /// Position eines Spiels – nil, wenn weder Stadion noch Spielort bekannt sind
    static func koordinate(_ spiel: Spiel) -> CLLocationCoordinate2D? {
        if let stadion = Vereinsverzeichnis.verein(spiel.heim)?.stadion?.koordinate { return stadion }
        guard let ort = spiel.ort, let wert = gemerkt[ort], wert.count == 2 else { return nil }
        return CLLocationCoordinate2D(latitude: wert[0], longitude: wert[1])
    }

    /// Im nächtlichen Datenabgleich: Spielorte kommender Spiele (nächste 60 Tage) ohne bekannte Position suchen.
    /// Jeder Ort wird nur einmal gesucht; höchstens 80 je Abgleich, mit Pause (Apple Karten begrenzt die Anfragen).
    static func fehlendeErmitteln(_ spiele: [Spiel]) async {
        guard !Datenpaket.aktiv else { return }   // kommen mit dem GitHub-Datenpaket
        let grenze = Date.now.addingTimeInterval(60 * 24 * 3600)
        let offen = Set(spiele.compactMap { spiel -> String? in
            guard !spiel.beendet, spiel.anstoss > .now, spiel.anstoss < grenze,
                  Vereinsverzeichnis.verein(spiel.heim)?.stadion?.koordinate == nil,
                  let ort = spiel.ort, gemerkt[ort] == nil else { return nil }
            return ort
        })
        var gesucht = 0
        for ort in offen {
            if Task.isCancelled || gesucht >= 80 { break }
            let anfrage = MKLocalSearch.Request()
            anfrage.naturalLanguageQuery = ort
            anfrage.resultTypes = [.address, .pointOfInterest]
            let treffer = try? await MKLocalSearch(request: anfrage).start().mapItems.first
            if let position = treffer?.placemark.coordinate {
                gemerkt[ort] = [position.latitude, position.longitude]
            } else {
                gemerkt[ort] = []
            }
            gesucht += 1
            try? await Task.sleep(for: .milliseconds(1200))
        }
        if gesucht > 0 { speichern() }
    }
}
