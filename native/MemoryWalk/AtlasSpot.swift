import Foundation
import CoreLocation

struct AtlasVisit {
    let trip: String
    let date: Double
    let lat: Double
    let lon: Double
    let asset: String?
    let startOnly: Bool
    var location: CLLocation { CLLocation(latitude:lat,longitude:lon) }
}

struct AtlasSpot: Identifiable {
    let id: String
    var items: [AtlasVisit]
    var first: AtlasVisit { items[0] }
    var visits: [AtlasVisit] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.trip).inserted }
    }
    var tripID: String? = nil
    var preferredCover: String? = nil
    var summary = ""
    var cover: String? {
        if let preferredCover, items.contains(where:{ $0.asset == preferredCover }) { return preferredCover }
        return items.lazy.compactMap { $0.asset }.first
    }
    var subtitle: String { tripID == nil ? "\(visits.count) 趟旅程" : summary }

    // Only cards receive these extra assets. Never feed them back into geographic grouping.
    static func cardItems(_ places:[AtlasSpot], media:[AtlasVisit],
                          accessible:([String]) -> Set<String>) -> [String:[AtlasVisit]] {
        var cards = Dictionary(grouping:places.flatMap { $0.items },by:{ $0.trip })
        var seen = cards.mapValues { Set($0.compactMap { $0.asset }) }
        let extra = media.filter { item in
            guard let asset = item.asset, cards[item.trip] != nil else { return false }
            return seen[item.trip,default:[]].insert(asset).inserted
        }
        if extra.isEmpty { return cards }
        let allowed = accessible(extra.compactMap { $0.asset })
        for item in extra {
            if let asset = item.asset, allowed.contains(asset) { cards[item.trip]?.append(item) }
        }
        return cards
    }

    // Select by geographic membership, then expand back to the complete journey.
    static func journeys(_ matches:[AtlasSpot], full:[String:[AtlasVisit]],
                          starts:[String:Double]) -> [AtlasSpot] {
        var seen = Set<String>()
        var cards = [AtlasSpot]()
        for place in matches {
            for visit in place.items where seen.insert(visit.trip).inserted {
                let id = visit.trip
                let date = Date(timeIntervalSince1970:starts[id] ?? visit.date)
                let label = date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM:.omitted)).minute(.twoDigits)) + " 旅程"
                var card = AtlasSpot(id:"trip:"+id,items:full[id] ?? [visit],label:label,
                                     path:place.path,scales:place.scales,address:place.address)
                card.tripID = id
                // Anchor the pin inside this city even when the trip started elsewhere.
                card.pinVisit = visit
                cards.append(card)
            }
        }
        return cards.sorted {
            let a = starts[$0.first.trip] ?? $0.first.date
            let b = starts[$1.first.trip] ?? $1.first.date
            return a == b ? $0.id < $1.id : a > b
        }
    }
    var pinVisit: AtlasVisit? = nil
    var pin: AtlasVisit { pinVisit ?? first }
    var label = ""
    var path: [String] = []
    var scales: [Double] = []
    var address: [String] = []
    var title: String {
        if !label.isEmpty { return label }
        return "待辨識地點"
    }

    static func group(_ input: [AtlasVisit]) -> [AtlasSpot] {
        // 3D cells avoid longitude discontinuities at the date line.
        struct Cell: Hashable { let x,y,z: Int }
        let width = 110.0
        var index = [Cell:[Int]]()
        var output = [AtlasSpot]()
        for item in input.sorted(by: { $0.date > $1.date }) {
            let a = item.lat * .pi / 180, b = item.lon * .pi / 180
            guard a.isFinite, b.isFinite, abs(item.lat) <= 90, abs(item.lon) <= 180 else { continue }
            let r = 6371000 / width
            let x = Int(floor(r*cos(a)*cos(b))), y = Int(floor(r*cos(a)*sin(b))), z = Int(floor(r*sin(a)))
            var best: Int?
            var distance = 25.0
            let point = item.location
            for dx in -1...1 { for dy in -1...1 { for dz in -1...1 {
                for i in index[Cell(x:x+dx,y:y+dy,z:z+dz)] ?? [] {
                    let d = point.distance(from:output[i].first.location)
                    if d <= distance { best = i; distance = d }
                }
            }}}
            if let i = best { output[i].items.append(item) }
            else {
                index[Cell(x:x,y:y,z:z),default:[]].append(output.count)
                output.append(AtlasSpot(id:"\(item.lat),\(item.lon)",items:[item]))
            }
        }
        return output
    }

    static func pages(_ spots: [AtlasSpot]) -> [[AtlasSpot]] {
        stride(from:0,to:spots.count,by:3).map { Array(spots[$0..<min($0+3,spots.count)]) }
    }
    static func unassigned(_ ids:Set<String>, places:[AtlasSpot]) -> Set<String> {
        var remaining = ids
        for place in places where !place.path.isEmpty && place.scales.last == 30000 {
            for visit in place.items { remaining.remove(visit.trip) }
        }
        return remaining
    }
    static func pinText(count:Int, world:Bool, journeys:Bool, cities:Bool) -> String {
        if journeys { return String(count) + " 趟" }
        if world { return String(count) + " 國家／地區" }
        return String(count) + (cities ? " 縣市" : " 地區")
    }
    static func regions(_ spots: [AtlasSpot], prefix: [String]) -> [AtlasSpot] {
        var list = [AtlasSpot]()
        var lookup = [String:Int]()
        for spot in spots {
            guard !spot.path.isEmpty, spot.path.starts(with:prefix) else { continue }
            guard spot.path.count > prefix.count else { list.append(spot); continue }
            let name = spot.path[prefix.count]
            if let i = lookup[name] { list[i].items.append(contentsOf:spot.items) }
            else {
                lookup[name] = list.count
                let path = prefix + [name]
                list.append(AtlasSpot(id:"region:"+path.joined(separator:"/"),items:spot.items,label:name,path:path,scales:Array(spot.scales.prefix(path.count))))
            }
        }
        return list
    }
}
