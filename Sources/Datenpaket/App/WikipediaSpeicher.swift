import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Gemeinsamer Zwischenspeicher für Wikipedia-Seiten. Tabelle, Fakten, Ligen-Aktualisierung und Stadionsuche
/// brauchen oft dieselbe Saisonseite – sie wird so nur einmal geladen (auch wenn mehrere gleichzeitig fragen).
actor WikipediaSpeicher {
    static let shared = WikipediaSpeicher()

    /// So lange gilt eine geladene Seite als frisch
    private let haltbarkeit: TimeInterval = 30 * 60

    private var seiten: [String: (text: String, zeit: Date)] = [:]
    /// Abrufe, die gerade laufen – eine zweite Anfrage wartet auf dasselbe Ergebnis
    private var laufend: [String: Task<String?, Never>] = [:]

    /// Text einer Seite aus dem Speicher – oder frisch über `laden`
    func text(wiki: String, titel: String, laden: @escaping @Sendable () async -> String?) async -> String? {
        let schluessel = wiki + "|" + titel
        if let eintrag = seiten[schluessel], Date.now.timeIntervalSince(eintrag.zeit) < haltbarkeit {
            return eintrag.text
        }
        if let abruf = laufend[schluessel] { return await abruf.value }
        let abruf = Task { await laden() }
        laufend[schluessel] = abruf
        let text = await abruf.value
        laufend[schluessel] = nil
        // Fehlgeschlagene Abrufe nicht merken – beim nächsten Mal wird es erneut versucht
        if let text { seiten[schluessel] = (text, .now) }
        return text
    }

    /// Beim Aktualisieren per Hand: Speicher leeren, damit wirklich neu geladen wird
    func leeren() {
        seiten.removeAll()
    }
}
