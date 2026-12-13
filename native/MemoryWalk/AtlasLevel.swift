import Foundation

struct AtlasLevel: Identifiable, Equatable {
    let name: String
    let meters: Double
    var id: String { name }
    static func levels(country: String?, region: String?, county: String?, city: String?, district: String?) -> [AtlasLevel] {
        var result = [AtlasLevel]()
        let fields: [(String?, Double)] = [(country,2400000.0),(region,450000),(county,110000),(city,30000),(district,6000)]
        for (value, scale) in fields {
            guard let text = value?.trimmingCharacters(in:.whitespacesAndNewlines), !text.isEmpty else { continue }
            if let i = result.firstIndex(where: { $0.name == text }) {
                if scale >= 30000 { result.remove(at:i) } else { continue }
            }
            result.append(AtlasLevel(name:text,meters:scale))
        }
        return result
    }
    // Keep the complete address for searching. Navigation stops at the city.
    static func route(_ address: [AtlasLevel]) -> [AtlasLevel] {
        guard let first = address.first else { return [] }
        if ["台灣","臺灣","Taiwan"].contains(first.name) {
            var path = [AtlasLevel(name:"台灣",meters:2400000)]
            if let city = address.dropFirst().first(where: { $0.name.hasSuffix("市") || $0.name.hasSuffix("縣") }) {
                path.append(AtlasLevel(name:city.name.replacingOccurrences(of:"台",with:"臺"),meters:30000))
            }
            return path
        }
        var path = address.filter { $0.meters >= 30000 }
        if let i = path.firstIndex(where: { $0.name.hasSuffix("市") && $0.meters != 2400000 }),
           path.dropFirst(i+1).allSatisfy({ $0.name.hasSuffix("區") || $0.name.hasSuffix("区") }) {
            path = Array(path.prefix(i)) + [AtlasLevel(name:path[i].name,meters:30000)]
        }
        return path
    }
    static func place(_ options:[String?], address:[String]) -> String {
        for case let raw? in options {
            let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if !value.isEmpty && !address.contains(value) &&
                !["台灣島","臺灣島","Taiwan Island","台灣","臺灣"].contains(value) { return value }
        }
        return address.last.map { $0 + "附近" } ?? "待辨識地點"
    }
    static func initial(_ levels: [AtlasLevel]) -> AtlasLevel? {
        levels.last(where: { $0.meters >= 30000 }) ?? levels.last
    }
    static func home(page: Int, active: String?, selected: String?) -> Bool {
        page == 0 && active == nil && selected == nil
    }
    static func usable(age: Double, accuracy: Double) -> Bool {
        (-5.0...120.0).contains(age) && (0.0...5000.0).contains(accuracy)
    }
}
