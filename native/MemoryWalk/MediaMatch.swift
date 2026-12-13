import Foundation
import CoreLocation

struct MediaMatch: Identifiable {
    let marker: PhotoMarker
    let reason: String
    var id: String { marker.assetID }
    var suggested: Bool { marker.method == "verified_gps" }

    static func evaluate(_ trip: RecordedTrip, id: String, time: Double, kind: MarkerKind,
                         location: CLLocation?, excluded: Bool, known: Set<String>) -> MediaMatch? {
        guard let end = trip.end, time >= trip.start, time <= end, !excluded,
              kind != .pin, !id.isEmpty, !id.hasPrefix("pin:"), !known.contains(id) else { return nil }
        let points = trip.points
        var low = 0, high = points.count
        while low < high {
            let mid = (low + high) / 2
            if points[mid].t < time { low = mid + 1 } else { high = mid }
        }
        var fix: RecordedFix?
        if low < points.count {
            let right = points[low]
            if right.t == time && !right.gap { fix = right }
            else if low > 0 && !right.gap {
                let left = points[low-1]
                if right.t-left.t <= 15 {
                    fix = time-left.t <= right.t-time ? left : right
                }
            }
        }
        var point: CLLocation?
        if let f = fix, !f.gap, (0.0...50.0).contains(f.accuracy) {
            point = CLLocation(latitude:f.lat,longitude:f.lon)
        }
        var method = "unknown", reason = "無可靠軌跡，待定位"
        var pos: CLLocationCoordinate2D?
        if let gps = location, CLLocationCoordinate2DIsValid(gps.coordinate) {
            pos = gps.coordinate
            method = "review_gps"
            reason = "位置待確認"
            if let point, (0.0...50.0).contains(gps.horizontalAccuracy), gps.distance(from:point) <= 50 {
                method = "verified_gps"
                reason = "時間與位置吻合"
            }
        } else if let point {
            pos = point.coordinate
            method = "time_match"
            reason = "依時間推估，待確認"
        }
        return MediaMatch(marker:PhotoMarker(id:UUID().uuidString,trip:trip.id,assetID:id,t:time,
            lat:pos?.latitude,lon:pos?.longitude,method:method,kind:kind),reason:reason)
    }
}
