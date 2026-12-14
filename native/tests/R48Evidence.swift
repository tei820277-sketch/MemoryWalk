import Foundation
import CoreLocation
import MapKit

func fix(_ lat:Double,_ t:Double,_ accuracy:Double = 6) -> RecordedFix {
    RecordedFix(t:t,lat:lat,lon:121.5,accuracy:accuracy,gap:true)
}
func journey(_ points:[RecordedFix]) -> RecordedTrip {
    RecordedTrip(id:"one",start:0,end:3600,points:points)
}
let media = AtlasVisit(trip:"one",date:10,lat:49,lon:121.5,asset:"remote",startOnly:false)
let home = AtlasVisit(trip:"one",date:10,lat:25.005,lon:121.5,asset:"local",startOnly:false)
for i in 0...2 {
    var points = [fix(25,0),fix(25.005,10),fix(25.01,20)]
    points[i] = fix(49,Double(i)*10)
    let trip = journey(points)
    let hints = trip.atlasEvidence([media,home])
    precondition(hints.allSatisfy { $0.lat < 26 && $0.trip == "one" })
    precondition(hints.contains { $0.asset == "local" })
    precondition(hints.contains { $0.startOnly })
    precondition(trip.points.count == 3 && trip.points[i].lat == 49)
}
precondition(journey([fix(49,0),fix(25,10)]).atlasEvidence([]).isEmpty)
precondition(journey([fix(25,0,900),fix(25.01,10),fix(25.02,20,200)]).atlasEvidence([]).isEmpty)
let crossing = journey([fix(25,0),fix(25.02,120),fix(25.04,240)]).atlasEvidence([])
precondition(crossing.map{$0.lat} == [25,25.02,25.04] && Set(crossing.map{$0.trip}).count == 1)
precondition(journey([fix(49,0),fix(49.01,60)]).atlasEvidence([]).count == 2)
let markers = (0..<19).map { i in
    PhotoMarker(id:String(i),trip:"one",assetID:String(i),t:Double(i),lat:25,lon:121.5+Double(i)*0.0001,method:"time_match")
}
let packed = RouteGroup.groups(markers,spacing:3000)
precondition(packed.count == 1 && packed[0].items.map{$0.id} == markers.map{$0.id})
precondition(RouteGroup.groups(markers,spacing:10).count == 19)
precondition(RouteGroup.groups([markers[0],markers[1]],spacing:80).count == 1)
print("PASS isolated first/interior/end jumps, ambiguous pair, accuracy, real remote route, crossing, 19 markers and zoom")

let lonely = journey([fix(49,0)]).atlasEvidence([media])
precondition(lonely.isEmpty && journey([]).atlasEvidence([media]).isEmpty)
precondition(AtlasSpot.unassigned(["one"],places:AtlasSpot.group(lonely)) == ["one"])
let equal = journey([fix(25,0),fix(25.001,10),fix(49,20),fix(49.001,30)])
precondition(equal.atlasEvidence([]).isEmpty)
for offset in [0,2,4] {
    var track = (0..<6).map { fix(25 + Double($0)*0.001,Double($0)*10) }
    track[offset] = fix(49,Double(offset)*10)
    track[offset+1] = fix(49.001,Double(offset+1)*10)
    let saved = journey(track)
    let accepted = saved.atlasEvidence([media])
    precondition(!accepted.isEmpty && accepted.allSatisfy { $0.lat < 26 })
    precondition(saved.points.count == 6 && saved.points[offset].lat == 49)
}
let leap = journey([fix(25,0),fix(25.001,10),fix(25.037,20),fix(25.002,30)])
let leapHints = leap.atlasEvidence([media])
precondition(leapHints.map{$0.lat} == [25,25.002])
let fast = journey([fix(25,0),fix(25.008,10),fix(25.016,20)])
precondition(fast.atlasEvidence([]).last?.lat == 25.016)
let places = AtlasSpot.group(leapHints)
let removed = AtlasVisit(trip:"one",date:10,lat:49,lon:121.5,asset:"deleted",startOnly:false)
let cards = AtlasSpot.cardItems(places,media:[media,media,removed]) { Set($0).subtracting(["deleted"]) }
var rows = AtlasSpot.journeys(places,full:cards,starts:["one":0])
precondition(rows.count == 1 && rows[0].items.compactMap{$0.asset} == ["remote"])
rows[0].preferredCover = "remote"
precondition(rows[0].cover == "remote" && rows[0].pin.lat < 26)
precondition(places.allSatisfy { $0.items.allSatisfy { $0.lat < 26 } })
print("PASS majority, ambiguous and sparse evidence, jump pairs, 4 km spike, train, cover isolation and inaccessible assets")
