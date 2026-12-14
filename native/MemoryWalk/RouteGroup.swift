import MapKit

struct RouteGroup: Identifiable {
    let id: String
    let position: MKMapPoint
    var items: [PhotoMarker]
    private struct Cell: Hashable { let x: Int; let y: Int }
    static func groups(_ markers:[PhotoMarker],spacing:Double) -> [RouteGroup] {
        let width = max(0.001,spacing)
        var buckets = [Cell:Int]()
        var result = [RouteGroup]()
        for item in markers {
            guard let lat = item.lat, let lon = item.lon else { continue }
            let coordinate = CLLocationCoordinate2D(latitude:lat,longitude:lon)
            guard CLLocationCoordinate2DIsValid(coordinate) else { continue }
            let point = MKMapPoint(coordinate)
            guard point.x.isFinite, point.y.isFinite else { continue }
            let x = Int(floor(point.x/width)), y = Int(floor(point.y/width))
            var match: Int?
            search: for dx in -1...1 {
                for dy in -1...1 {
                    guard let i = buckets[Cell(x:x+dx,y:y+dy)] else { continue }
                    let anchor = result[i].position
                    if abs(anchor.x-point.x) < width && abs(anchor.y-point.y) < width {
                        match = i
                        break search
                    }
                }
            }
            if let i = match {
                result[i].items.append(item)
            } else {
                buckets[Cell(x:x,y:y)] = result.count
                result.append(RouteGroup(id:item.id,position:point,items:[item]))
            }
        }
        return result
    }
}
