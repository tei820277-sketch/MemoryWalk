import Foundation
import CoreLocation

func rejects<T>(_ run: () throws -> T) {
    do { _ = try run(); fatalError("unexpected success") } catch {}
}
let store = try TripStore()
try store.begin("a",100)
rejects { try store.snapshot() }
let p = CLLocation(coordinate:.init(latitude:25,longitude:121),altitude:0,horizontalAccuracy:6,verticalAccuracy:8,timestamp:Date(timeIntervalSince1970:105))
try store.append("a",p,gap:true)
try store.finish("a",120)
func marker(_ key:String,_ kind:MarkerKind,_ asset:String,trip:String="a") -> PhotoMarker {
    PhotoMarker(id:key,trip:trip,assetID:asset,t:105,lat:25,lon:121,method:"manual",kind:kind)
}
let pin = marker("p",.pin,"pin:p")
let photo = marker("f",.photo,"image")
let video = marker("v",.video,"movie")
let hidden = marker("h",.photo,"ignore")
for item in [pin,photo,video,hidden] { try store.addPhoto(item) }
try store.exclude(hidden)
let bytes = try store.snapshot().encoded()
let archive = try WalkArchive.decode(bytes)
let envelope = try JSONDecoder().decode(WalkArchive.Envelope.self,from:bytes)
let corrupt = try JSONEncoder().encode(WalkArchive.Envelope(payload:envelope.payload,checksum:Data([0])))
rejects { try WalkArchive.decode(corrupt) }
rejects { try WalkArchive.decode(Data(bytes.prefix(10))) }
rejects { try WalkArchive(version:2,entries:[]).validate() }
try store.deleteTrip("a")
try store.begin("live",199)
rejects { try store.restore(archive) }
try store.finish("live",210)
let n = try store.restore(archive)
let db = try TripStore()
let list = try db.trips()
let saved = list.first { $0.id=="a" }!
precondition(n==1 && list.count==2 && saved.points.count==1 && saved.points[0].gap && saved.points[0].t==105 && saved.points[0].accuracy==6)
let rows = try db.photos("a")
let excluded = try db.exclusions("a")
precondition(Set(rows.map { $0.kind.rawValue }) == ["PIN","VIDEO","PHOTO"] && excluded == ["ignore"])
rejects { try db.relink(pin,to:"other") }
rejects { try db.relink(photo,to:"ignore") }
rejects { try db.relink(photo,to:"movie") }
try db.relink(photo,to:"new")
let again = try db.restore(archive)
let updated = try db.photos("a").first { $0.id=="f" }
precondition(again==0 && updated?.assetID=="new" && updated?.lat==25 && updated?.method=="manual")
func entry(_ id:String,_ rows:[PhotoMarker]) -> WalkArchive.Entry {
    WalkArchive.Entry(trip:RecordedTrip(id:id,start:100,end:120,points:[]),markers:rows,excluded:[])
}
let collision = WalkArchive(version:1,entries:[entry("ok",[]),entry("bad",[marker("v",.video,"other",trip:"bad")])])
try collision.validate()
rejects { try db.restore(collision) }
let after = try db.trips()
precondition(Set(after.map { $0.id }) == ["live","a"])
let grouped = AtlasSpot.group(try db.atlasVisits())
precondition(grouped.count==1 && grouped[0].visits.count==1 && grouped[0].items.count==3)
print("PASS integrity, version, active lock, GPS, exclusions, pin, relink, duplicate, conflict rollback and atlas")

let legacy = try WalkArchive.decode(WalkArchive(version:1,entries:[entry("old",[])]).encoded())
precondition(legacy.entries[0].style == nil)
let style = JourneyStyle(name:"木柵河濱",cover:"new")
try style.save("a")
let fullBackup = try WalkArchive.decode(db.snapshot().encoded())
try db.deleteTrip("a")
precondition(JourneyStyle.read("a").name.isEmpty)
let restored = try db.restore(fullBackup)
precondition(restored == 1 && JourneyStyle.read("a").name == style.name && JourneyStyle.read("a").cover == "new")
let restoredMarker = try db.photos("a").first { $0.id == "f" }!
try db.relink(restoredMarker,to:"replacement")
precondition(JourneyStyle.read("a").cover == "replacement")
try JourneyStyle(name:"本機",cover:nil).save("a")
let duplicate = try db.restore(fullBackup)
precondition(duplicate == 0 && JourneyStyle.read("a").name == "本機")
var mismatch = entry("other",[])
mismatch.style = style
rejects { try WalkArchive(version:1,entries:[mismatch]).validate() }
var staged = entry("rollback",[])
staged.style = JourneyStyle(name:"不應寫入",cover:nil)
rejects { try db.restore(WalkArchive(version:1,entries:[staged,collision.entries[1]])) }
precondition(JourneyStyle.read("rollback").name.isEmpty)
func sampleFix(_ lat: Double,_ t:Double,_ accuracy:Double = 8) -> RecordedFix {
    RecordedFix(t:t,lat:lat,lon:121,accuracy:accuracy,gap:false)
}
let roundTrip = RecordedTrip(id:"loop",start:0,end:10,points:[sampleFix(25,1),sampleFix(25.02,2),sampleFix(25.04,3,900),sampleFix(25,4)])
let routeHints = roundTrip.atlasSamples()
precondition(routeHints.count == 1 && routeHints[0].lat == 25.02 && routeHints[0].trip == "loop")
let longRoute = RecordedTrip(id:"long",start:0,end:200,points:(0..<100).map { sampleFix(25 + Double($0)*0.02,Double($0)) })
precondition(longRoute.atlasSamples().count == 13)
precondition(longRoute.atlasSamples().last?.lat == longRoute.points.last?.lat)
print("PASS legacy v1, style round trip, relink, conflict rollback, sample loop and cap")
