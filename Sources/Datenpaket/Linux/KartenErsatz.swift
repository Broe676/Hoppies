#if !canImport(MapKit)
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Ersatz für Apple Karten (MapKit/CoreLocation) unter Linux.
// Die Datenleser der App suchen Stadien und Spielorte mit MKLocalSearch – auf dem Ubuntu-Rechner von GitHub
// übernimmt das die freie Suche von OpenStreetMap (Nominatim). Nachgebildet ist nur, was die Datenleser nutzen.
// Nutzungsregeln von Nominatim: höchstens 1 Anfrage pro Sekunde, aussagekräftige Kennung – beides eingehalten,
// und jedes Ergebnis wird im Zustand des Generators gemerkt (Stadien einmal pro Saison).

typealias CLLocationDegrees = Double
typealias CLLocationDistance = Double

struct CLLocationCoordinate2D: Codable, Hashable {
    var latitude: CLLocationDegrees
    var longitude: CLLocationDegrees

    init(latitude: CLLocationDegrees, longitude: CLLocationDegrees) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

final class CLLocation {
    let coordinate: CLLocationCoordinate2D

    init(latitude: CLLocationDegrees, longitude: CLLocationDegrees) {
        coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Entfernung in Metern (Großkreis)
    func distance(from andere: CLLocation) -> CLLocationDistance {
        let r = 6_371_000.0
        let b1 = coordinate.latitude * .pi / 180, b2 = andere.coordinate.latitude * .pi / 180
        let db = b2 - b1
        let dl = (andere.coordinate.longitude - coordinate.longitude) * .pi / 180
        let a = sin(db / 2) * sin(db / 2) + cos(b1) * cos(b2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(a.squareRoot(), (1 - a).squareRoot())
    }
}

struct MKCoordinateSpan {
    var latitudeDelta: CLLocationDegrees
    var longitudeDelta: CLLocationDegrees
}

struct MKCoordinateRegion {
    var center: CLLocationCoordinate2D
    var span: MKCoordinateSpan

    init(center: CLLocationCoordinate2D, latitudinalMeters: CLLocationDistance, longitudinalMeters: CLLocationDistance) {
        self.center = center
        let breite = latitudinalMeters / 111_000
        let laenge = longitudinalMeters / (111_000 * max(cos(center.latitude * .pi / 180), 0.01))
        span = MKCoordinateSpan(latitudeDelta: breite, longitudeDelta: laenge)
    }
}

struct MKPointOfInterestCategory: Hashable {
    let rawValue: String
    static let stadium = MKPointOfInterestCategory(rawValue: "stadium")
    static let soccer = MKPointOfInterestCategory(rawValue: "soccer")
}

final class MKPlacemark {
    let coordinate: CLLocationCoordinate2D
    init(coordinate: CLLocationCoordinate2D) { self.coordinate = coordinate }
}

final class MKMapItem {
    let placemark: MKPlacemark
    let name: String?
    let pointOfInterestCategory: MKPointOfInterestCategory?

    init(placemark: MKPlacemark, name: String?, pointOfInterestCategory: MKPointOfInterestCategory?) {
        self.placemark = placemark
        self.name = name
        self.pointOfInterestCategory = pointOfInterestCategory
    }
}

struct MKError: Error {
    enum Code { case loadingThrottled, serverFailure }
    let code: Code
}

final class MKLocalSearch {

    struct ResultType: OptionSet {
        let rawValue: Int
        static let address = ResultType(rawValue: 1)
        static let pointOfInterest = ResultType(rawValue: 2)
    }

    final class Request {
        var naturalLanguageQuery: String?
        var resultTypes: ResultType = [.address, .pointOfInterest]
        var region: MKCoordinateRegion?
        init() {}
    }

    struct Response {
        let mapItems: [MKMapItem]
    }

    private let request: Request
    init(request: Request) { self.request = request }

    /// Zeitpunkt der letzten Anfrage – Nominatim erlaubt höchstens eine pro Sekunde
    private static var letzteAnfrage = Date.distantPast

    private struct Treffer: Decodable {
        let lat: String
        let lon: String
        let name: String?
        let display_name: String?
        let category: String?
        let type: String?
        let extratags: [String: String]?
    }

    func start() async throws -> Response {
        guard let begriff = request.naturalLanguageQuery?.trimmingCharacters(in: .whitespacesAndNewlines), !begriff.isEmpty,
              var teile = URLComponents(string: "https://nominatim.openstreetmap.org/search") else { return Response(mapItems: []) }
        var parameter = [
            URLQueryItem(name: "q", value: begriff),
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "extratags", value: "1"),
            URLQueryItem(name: "accept-language", value: "de")
        ]
        if request.resultTypes == .address { parameter.append(URLQueryItem(name: "layer", value: "address")) }
        if request.resultTypes == .pointOfInterest { parameter.append(URLQueryItem(name: "layer", value: "poi")) }
        if let region = request.region {
            let c = region.center, s = region.span
            let box = [c.longitude - s.longitudeDelta / 2, c.latitude + s.latitudeDelta / 2,
                       c.longitude + s.longitudeDelta / 2, c.latitude - s.latitudeDelta / 2]
            parameter.append(URLQueryItem(name: "viewbox", value: box.map { String(format: "%.5f", $0) }.joined(separator: ",")))
            parameter.append(URLQueryItem(name: "bounded", value: "1"))
        }
        teile.queryItems = parameter
        guard let url = teile.url else { return Response(mapItems: []) }

        // Abstand zur letzten Anfrage einhalten
        let warten = Self.letzteAnfrage.addingTimeInterval(1.2).timeIntervalSinceNow
        if warten > 0 { try? await Task.sleep(for: .seconds(warten)) }
        Self.letzteAnfrage = .now

        var anfrage = URLRequest(url: url, timeoutInterval: 30)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        let (daten, antwort) = try await URLSession.shared.data(for: anfrage)
        let status = (antwort as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 || status == 503 { throw MKError(code: .loadingThrottled) }
        guard status == 200 else { throw MKError(code: .serverFailure) }
        let treffer = (try? JSONDecoder().decode([Treffer].self, from: daten)) ?? []
        let eintraege = treffer.compactMap { t -> MKMapItem? in
            guard let breite = Double(t.lat), let laenge = Double(t.lon) else { return nil }
            let name = (t.name?.isEmpty == false ? t.name : nil) ?? t.display_name?.components(separatedBy: ",").first
            return MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: breite, longitude: laenge)),
                             name: name, pointOfInterestCategory: Self.kategorie(t.category, t.type, sport: t.extratags?["sport"]))
        }
        return Response(mapItems: eintraege)
    }

    /// OpenStreetMap-Merkmale → Kategorie wie bei Apple Karten
    private static func kategorie(_ klasse: String?, _ typ: String?, sport: String?) -> MKPointOfInterestCategory? {
        guard klasse == "leisure" else { return nil }
        switch typ {
        case "stadium": return .stadium
        case "pitch", "sports_centre": return (sport ?? "").contains("soccer") || sport == nil ? .soccer : nil
        default: return nil
        }
    }
}
#endif
