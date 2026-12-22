import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Liest die Dateien aus einer ZIP-Datei (ohne Zusatz-Bibliotheken).
/// Unterstützt unkomprimierte und normal komprimierte ("Deflate") Einträge – das, was der Mac beim
/// "Komprimieren" und das Terminal-Programm "zip" erzeugen.
nonisolated enum ZipLeser {

    struct Eintrag {
        let name: String
        let daten: Data
    }

    enum Fehler: LocalizedError {
        case keineZipDatei
        case nichtUnterstuetzt
        case zuGross

        var errorDescription: String? {
            switch self {
            case .keineZipDatei: String(localized: "Die Datei ist keine gültige ZIP-Datei.")
            case .nichtUnterstuetzt: String(localized: "Diese ZIP-Datei verwendet ein nicht unterstütztes Format.")
            case .zuGross: String(localized: "Die ZIP-Datei ist zu groß (höchstens 500 MB entpackt).")
            }
        }
    }

    /// Obergrenze für den entpackten Inhalt – schützt davor, dass eine riesige ZIP-Datei den Speicher füllt
    static let hoechstGroesse = 500 * 1024 * 1024

    /// Alle Dateien der ZIP-Datei (Ordner und Mac-Hilfsdateien werden übersprungen)
    static func eintraege(aus zip: Data) throws -> [Eintrag] {
        let bytes = [UInt8](zip)
        guard let ende = endeDesInhaltsverzeichnisses(bytes) else { throw Fehler.keineZipDatei }

        let anzahl = Int(lese16(bytes, ende + 10))
        var position = Int(lese32(bytes, ende + 16))
        var ergebnis: [Eintrag] = []
        var gesamt = 0

        // Das zentrale Inhaltsverzeichnis am Ende der Datei listet alle Einträge zuverlässig auf
        for _ in 0..<anzahl {
            guard position + 46 <= bytes.count, lese32(bytes, position) == 0x02014b50 else { throw Fehler.keineZipDatei }
            let methode = lese16(bytes, position + 10)
            let komprimiert = Int(lese32(bytes, position + 20))
            let entpacktGroesse = Int(lese32(bytes, position + 24))
            let namenLaenge = Int(lese16(bytes, position + 28))
            let extraLaenge = Int(lese16(bytes, position + 30))
            let kommentarLaenge = Int(lese16(bytes, position + 32))
            let lokalerKopf = Int(lese32(bytes, position + 42))
            guard position + 46 + namenLaenge <= bytes.count else { throw Fehler.keineZipDatei }
            let name = String(decoding: bytes[(position + 46)..<(position + 46 + namenLaenge)], as: UTF8.self)
            position += 46 + namenLaenge + extraLaenge + kommentarLaenge

            // Ordner und Mac-Hilfsdateien überspringen
            if name.hasSuffix("/") || name.hasPrefix("__MACOSX") || (name as NSString).lastPathComponent.hasPrefix("._") { continue }

            // Angegebene Größe vor dem Entpacken prüfen
            gesamt += entpacktGroesse
            guard gesamt <= hoechstGroesse else { throw Fehler.zuGross }

            // Lokaler Kopf: dort beginnen die eigentlichen Daten
            guard lokalerKopf + 30 <= bytes.count, lese32(bytes, lokalerKopf) == 0x04034b50 else { throw Fehler.keineZipDatei }
            let start = lokalerKopf + 30 + Int(lese16(bytes, lokalerKopf + 26)) + Int(lese16(bytes, lokalerKopf + 28))
            guard start + komprimiert <= bytes.count else { throw Fehler.keineZipDatei }
            let rohdaten = Data(bytes[start..<(start + komprimiert)])

            switch methode {
            case 0:  // unkomprimiert
                ergebnis.append(Eintrag(name: name, daten: rohdaten))
            case 8:  // Deflate – entpackt mit Apples Compression-Funktionen
                guard let entpackt = try? (rohdaten as NSData).decompressed(using: .zlib) as Data else { throw Fehler.nichtUnterstuetzt }
                // Falls die Größenangabe im Verzeichnis nicht stimmt, zählt die tatsächliche Größe
                gesamt += entpackt.count - entpacktGroesse
                guard gesamt <= hoechstGroesse else { throw Fehler.zuGross }
                ergebnis.append(Eintrag(name: name, daten: entpackt))
            default:
                throw Fehler.nichtUnterstuetzt
            }
        }
        return ergebnis
    }

    // MARK: - Hilfsfunktionen

    /// Sucht den Datensatz "Ende des Inhaltsverzeichnisses" (steht ganz am Ende der Datei)
    private static func endeDesInhaltsverzeichnisses(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let fruehester = max(0, bytes.count - 22 - 65_535)
        var i = bytes.count - 22
        while i >= fruehester {
            if lese32(bytes, i) == 0x06054b50 { return i }
            i -= 1
        }
        return nil
    }

    private static func lese16(_ b: [UInt8], _ i: Int) -> UInt16 {
        UInt16(b[i]) | UInt16(b[i + 1]) << 8
    }

    private static func lese32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
}
