import Foundation
import CoreLocation

let points = [0,10,20,50,60].map { RecordedFix(t:Double($0),lat:25,lon:121,accuracy:5,gap:$0 == 50) }
let trip = RecordedTrip(id:"demo",start:0,end:65,points:points)
let here = CLLocation(latitude:25,longitude:121)
func check(_ t:Double, _ gps:CLLocation? = here, kind:MarkerKind = .photo, excluded:Bool = false, known:Set<String> = []) -> MediaMatch? {
    MediaMatch.evaluate(trip,id:"asset",time:t,kind:kind,location:gps,excluded:excluded,known:known)
}
precondition(check(-1) == nil && check(66) == nil)
precondition(check(10)?.suggested == true)
precondition(check(12,kind:.video)?.marker.kind == .video)
precondition(check(10,CLLocation(latitude:24,longitude:121))?.suggested == false)
precondition(check(12,nil)?.marker.method == "time_match")
precondition(check(35,nil)?.marker.lat == nil && check(50)?.suggested == false)
precondition(check(62,nil)?.marker.lat == nil)
precondition(check(10,excluded:true) == nil && check(10,known:["asset"]) == nil)
precondition(check(10,kind:.pin) == nil)
let batch = (0..<100).compactMap { MediaMatch.evaluate(trip,id:String($0),time:10,kind:.photo,location:here,excluded:false,known:[]) }
precondition(Set(batch.map { $0.id }).count == 100)
print("PASS R4-2 time, GPS, video, review, gaps, exclusions, duplicate, pin and 100 candidates")
