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
    var cover: String? { items.lazy.compactMap { $0.asset }.first }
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
