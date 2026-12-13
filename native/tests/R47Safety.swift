import Foundation
import CoreLocation

let store = try TripStore()
try store.begin("past",1)
try store.finish("past",2)
try store.begin("live",10)
var gate = FixGate()
gate.start(10)
var trip = RecordedTrip(id:"live",start:10,end:nil,points:[])
func add(_ t:Double, _ gap:Bool) throws {
    guard gate.permits(t) else { return }
    let fix = CLLocation(coordinate:.init(latitude:25,longitude:121+t/1000),altitude:0,horizontalAccuracy:8,verticalAccuracy:9,timestamp:Date(timeIntervalSince1970:t))
    try store.append("live",fix,gap:gap)
    trip.points.append(RecordedFix(t:t,lat:25,lon:121+t/1000,accuracy:8,gap:gap))
}
try add(11,false)
gate.stop()
try add(12,false)
gate.start(15)
try add(14,false)
try add(16,true)
let records = try store.trips()
let actual = records.first { $0.id=="live" }!
precondition(records.count==2 && actual.points.count==2 && actual.points.last?.gap == true)
precondition(actual.distance == 0 && trip.distance == 0 && records.last?.points.isEmpty == true)
try store.finish("live",20)
for (id,kind) in [("image",MarkerKind.photo),("video",.video),("pin:1",.pin)] {
    try store.addPhoto(PhotoMarker(id:id,trip:"live",assetID:id,t:16,lat:25,lon:121,method:"manual",kind:kind))
}
let archive = try WalkArchive.decode(store.snapshot().encoded())
try store.deleteTrip("live")
let count = try store.restore(archive)
let visits = try store.atlasVisits()
let pending = MediaVisibility.eligible(visits,available:[])
precondition(count==1 && pending.count==1 && pending[0].asset==nil)
let partial = MediaVisibility.eligible(visits,available:["video"])
precondition(partial.count==2 && partial.contains { $0.asset=="video" })
let original = try store.photos("live")
precondition(original.count==3)
let fallback = AtlasVisit(trip:"live",date:10,lat:25,lon:121,asset:nil,startOnly:true)
let only = visits.filter { $0.asset != nil } + [fallback]
precondition(MediaVisibility.eligible(only,available:[]).first?.startOnly==true)
precondition(MediaVisibility.eligible(only,available:["image"]).count==1)
let root = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("names")
let cache = AtlasNameCache(root:root)
let name = AtlasName(path:["台灣","台北市"],label:"大安森林公園")
try cache.write(name,key:"25,121")
precondition(AtlasNameCache(root:root).read("25,121")==name && cache.read("new")==nil)
var pendingNames:Set<Int> = [0,1,2,3]
precondition(AtlasNameCache.next(pending:pendingNames,preferred:[3],visible:[1,3])==3)
pendingNames.remove(3)
precondition(AtlasNameCache.next(pending:pendingNames,preferred:[3],visible:[1,3])==1)
precondition(AtlasNameCache.next(pending:pendingNames,preferred:[],visible:[])==0)
print("PASS pause filter, SQLite gap, history, restore, inaccessible assets, pin, fallback, cache and priority")
