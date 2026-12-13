import Foundation
func v(_ id:String,_ t:Double,_ lat:Double,_ asset:String?) -> AtlasVisit {
    AtlasVisit(trip:id,date:t,lat:lat,lon:121,asset:asset,startOnly:asset==nil)
}
let seven = (0..<7).map { v(String($0),Double($0),25+Double($0)/100,"image") }
for n in 0...7 {
    let list = AtlasSpot.group(Array(seven.prefix(n)))
    let pages = AtlasSpot.pages(list)
    precondition(pages.flatMap { $0 }.map(\.id) == list.map(\.id))
    precondition(pages.allSatisfy { (1...3).contains($0.count) })
    if n == 7 { precondition(pages.map(\.count) == [3,3,1]) }
}
let visits = [v("a",9,25,"new"),v("a",8,25.0001,"old"),v("b",7,25.0002,"clip")]
let group = AtlasSpot.group(visits)
precondition(group.count == 1 && group[0].visits.count == 2 && group[0].cover == "new")
precondition(AtlasSpot.group(Array(visits.dropFirst()))[0].cover == "old")
precondition(AtlasSpot.group([v("a",9,25,nil)])[0].cover == nil)
var areas = AtlasSpot.group(seven)
for i in areas.indices { areas[i].path = ["台灣",i == 0 ? "新北市" : "台北市"] }
precondition(AtlasSpot.regions(areas,prefix:[]).count == 1)
precondition(AtlasSpot.regions(areas,prefix:["台灣"]).count == 2)
precondition(AtlasSpot.regions(areas,prefix:["台灣","台北市"]).count == 6)
print("PASS pages 0-7, grouping, visits, fallback, geography")
