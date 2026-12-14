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
let home = AtlasVisit(trip:"one",date:10,lat:25,lon:121.5,asset:"local",startOnly:false)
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
precondition(journey([fix(25,0,900),fix(25.01,10),fix(25.02,20,200)]).atlasEvidence([]).map{$0.lat} == [25.01])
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
