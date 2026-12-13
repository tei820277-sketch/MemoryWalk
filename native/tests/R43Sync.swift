import Foundation
import CoreLocation

let db = try TripStore()
func marker(_ trip:String,_ id:String,_ kind:MarkerKind) -> PhotoMarker {
    PhotoMarker(id:trip+id,trip:trip,assetID:id,t:2,lat:25,lon:121,method:"manual",kind:kind)
}
for trip in ["a","b"] {
    try db.begin(trip,1)
    try db.append(trip,CLLocation(latitude:25,longitude:121),gap:false)
    try db.finish(trip,Date().timeIntervalSince1970+1)
    try db.addPhoto(marker(trip,"photo",.photo))
    try db.addPhoto(marker(trip,"video",.video))
    try db.addPhoto(marker(trip,"pin:1",.pin))
}
let photo = marker("a","photo",.photo)
try db.exclude(photo)
let reopened = try TripStore()
let blocked = try reopened.exclusions("a")
let other = try reopened.photos("b")
precondition(blocked == ["photo"] && other.count == 3)
try db.addPhoto(photo)
let cleared = try db.exclusions("a")
precondition(cleared.isEmpty)
do { try db.exclude(marker("a","pin:1",.pin)); fatalError("pin removed") } catch {}
try db.exclude(marker("a","video",.video))
for _ in 0..<2 { try db.clearDeletedMedia(["video","pin:1","unrelated"]) }
let trips = try db.trips()
precondition(trips.count == 2 && trips.allSatisfy { $0.points.count == 1 })
for id in ["a","b"] {
    let rows = try db.photos(id)
    let denied = try db.exclusions(id)
    precondition(Set(rows.map { $0.assetID }) == ["photo","pin:1"] && denied.isEmpty)
}
try db.exclude(photo)
try db.deleteTrip("a")
let stale = try db.exclusions("a")
precondition(stale.isEmpty)
print("PASS trip-scoped exclusion, reopen, restore, deletion replay, protected pins, GPS and cleanup")
