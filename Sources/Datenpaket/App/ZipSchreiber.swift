import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Schreibt eine einfache ZIP-Datei (ohne Komprimierung – Fotos sind als JPEG ohnehin schon klein).
/// Das Gegenstück zum `ZipLeser`.
nonisolated struct ZipSchreiber {
    private var daten = Data()
    private var verzeichnis = Data()
    private var anzahl = 0

    /// Fügt eine Datei hinzu, z. B. "daten.json" oder "fotos/1.jpg"
    mutating func hinzufuegen(name: String, inhalt: Data) {
        let namenBytes = Data(name.utf8)
        let pruefsumme = Self.crc32(inhalt)
        let position = UInt32(daten.count)

        // Lokaler Kopf + Dateiinhalt
        daten.append(Self.u32(0x04034b50))
        daten.append(Self.u16(20))            // benötigte Version
        daten.append(Self.u16(0x0800))        // Dateinamen in UTF-8
        daten.append(Self.u16(0))             // Methode: unkomprimiert
        daten.append(Self.u16(0)); daten.append(Self.u16(0x21))  // Uhrzeit/Datum (1980-01-01)
        daten.append(Self.u32(pruefsumme))
        daten.append(Self.u32(UInt32(inhalt.count)))
        daten.append(Self.u32(UInt32(inhalt.count)))
        daten.append(Self.u16(UInt16(namenBytes.count)))
        daten.append(Self.u16(0))
        daten.append(namenBytes)
        daten.append(inhalt)

        // Eintrag im zentralen Inhaltsverzeichnis
        verzeichnis.append(Self.u32(0x02014b50))
        verzeichnis.append(Self.u16(20)); verzeichnis.append(Self.u16(20))
        verzeichnis.append(Self.u16(0x0800)); verzeichnis.append(Self.u16(0))
        verzeichnis.append(Self.u16(0)); verzeichnis.append(Self.u16(0x21))
        verzeichnis.append(Self.u32(pruefsumme))
        verzeichnis.append(Self.u32(UInt32(inhalt.count)))
        verzeichnis.append(Self.u32(UInt32(inhalt.count)))
        verzeichnis.append(Self.u16(UInt16(namenBytes.count)))
        verzeichnis.append(Self.u16(0)); verzeichnis.append(Self.u16(0))   // Extra, Kommentar
        verzeichnis.append(Self.u16(0)); verzeichnis.append(Self.u16(0))   // Disk, interne Attribute
        verzeichnis.append(Self.u32(0))                                     // externe Attribute
        verzeichnis.append(Self.u32(position))
        verzeichnis.append(namenBytes)
        anzahl += 1
    }

    /// Die fertige ZIP-Datei
    func fertig() -> Data {
        var ergebnis = daten
        ergebnis.append(verzeichnis)
        ergebnis.append(Self.u32(0x06054b50))
        ergebnis.append(Self.u16(0)); ergebnis.append(Self.u16(0))
        ergebnis.append(Self.u16(UInt16(anzahl))); ergebnis.append(Self.u16(UInt16(anzahl)))
        ergebnis.append(Self.u32(UInt32(verzeichnis.count)))
        ergebnis.append(Self.u32(UInt32(daten.count)))
        ergebnis.append(Self.u16(0))
        return ergebnis
    }

    // MARK: - Hilfsfunktionen

    private static func u16(_ wert: UInt16) -> Data { Data([UInt8(wert & 0xff), UInt8(wert >> 8)]) }
    private static func u32(_ wert: UInt32) -> Data {
        Data([UInt8(wert & 0xff), UInt8((wert >> 8) & 0xff), UInt8((wert >> 16) & 0xff), UInt8(wert >> 24)])
    }

    /// Prüfsumme, die jede ZIP-Datei für ihre Einträge verlangt
    private static let tabelle: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private static func crc32(_ daten: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        daten.withUnsafeBytes { bytes in
            for byte in bytes { c = tabelle[Int((c ^ UInt32(byte)) & 0xff)] ^ (c >> 8) }
        }
        return c ^ 0xFFFFFFFF
    }
}
