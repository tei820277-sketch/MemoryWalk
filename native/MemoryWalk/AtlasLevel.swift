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
