import Foundation

final class CatalogService {
    private var cached: [String: Any]?

    func catalog(force: Bool = false) throws -> [String: Any] {
        if let cached = cached, !force { return cached }

        guard let url = Bundle.main.url(forResource: "all-catalog", withExtension: "json") else {
            throw NSError(domain: "WiwyXuper", code: 1, userInfo: [NSLocalizedDescriptionKey: "Catálogo no incluido en el bundle"])
        }
        let data = try Data(contentsOf: url)
        let raw = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] ?? [:]
        var channels = raw["channels"] as? [[String: Any]] ?? []

        // El exportador PC guarda la señal en options[0].url.
        for i in channels.indices {
            if channels[i]["url"] == nil,
               let options = channels[i]["options"] as? [[String: Any]],
               let first = options.first,
               let u = first["url"] {
                channels[i]["url"] = u
            }
        }

        var countrySet: [String] = []
        var counts: [String: Int] = [:]
        var sports = 0
        for channel in channels {
            let country = Self.text(channel["country"])
            if !country.isEmpty && !countrySet.contains(country) { countrySet.append(country) }
            let source = Self.text(channel["source"])
            if !source.isEmpty { counts[source, default: 0] += 1 }
            let group = Self.fold(channel["group"])
            let category = Self.fold(channel["category"])
            if group == "deportes" || category == "deportes" { sports += 1 }
        }
        countrySet.sort { Self.fold($0) < Self.fold($1) }

        let result: [String: Any] = [
            "returnValue": true,
            "version": "2.0.7",
            "channels": channels,
            "countries": countrySet,
            "sources": [
                "total": channels.count,
                "sports": sports,
                "counts": counts
            ]
        ]
        cached = result
        return result
    }

    static func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    static func fold(_ value: Any?) -> String {
        return text(value).lowercased()
            .replacingOccurrences(of: "á", with: "a")
            .replacingOccurrences(of: "é", with: "e")
            .replacingOccurrences(of: "í", with: "i")
            .replacingOccurrences(of: "ó", with: "o")
            .replacingOccurrences(of: "ú", with: "u")
            .replacingOccurrences(of: "ñ", with: "n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func bootstrapScriptSource() -> String? {
        guard let result = try? CatalogService().catalog(),
              let data = try? JSONSerialization.data(withJSONObject: result, options: []),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return "window.__WIWY_CATALOG__ = \(json);"
    }
}
