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

let nearby = AtlasSpot.group([v("walk",9,25,"a"),v("walk",8,25.00045,"b")])
precondition(nearby.count == 2)
precondition(AtlasSpot.regions(nearby,prefix:[]).isEmpty)
var mixed = nearby
mixed[0].path = ["台灣","臺北市"]
mixed[0].scales = [2400000,30000]
precondition(AtlasSpot.regions(mixed,prefix:[]).map { $0.title } == ["台灣"])
mixed[1].path = mixed[0].path
mixed[1].scales = mixed[0].scales
let cities = AtlasSpot.regions(mixed,prefix:["台灣"])
precondition(cities.count == 1 && cities[0].visits.count == 1)
precondition(cities[0].scales.last == 30000)
print("PASS pages 0-7, grouping, visits, fallback, geography")

let mu = (0..<6).map { v("mu",Double(10+$0),25+Double($0)/1000,"pic"+String($0)) }
let recorded = mu + [v("later",50,25,"another")]
let byTrip = Dictionary(grouping:recorded,by:{ $0.trip })
let startTimes = ["mu":9.0,"later":49.0]
let cityA = AtlasSpot.group(Array(recorded.prefix(5)) + [recorded[6]])
let cityB = AtlasSpot.group([recorded[5]])
let aCards = AtlasSpot.journeys(cityA,full:byTrip,starts:startTimes)
let bCards = AtlasSpot.journeys(cityB,full:byTrip,starts:startTimes)
precondition(aCards.map { $0.first.trip } == ["later","mu"])
precondition(bCards.count == 1 && bCards[0].id == aCards[1].id)
precondition(aCards[1].items.count == 6 && bCards[0].items.count == 6)
precondition(bCards[0].pin.lat == recorded[5].lat)
precondition(AtlasSpot.journeys(cityA + cityB,full:byTrip,starts:startTimes).count == 2)
var card = bCards[0]
card.preferredCover = "pic3"
precondition(card.cover == "pic3")
card.items.removeAll { $0.asset == "pic3" }
precondition(card.cover != "pic3" && card.cover != nil)
card.preferredCover = "another"
precondition(card.cover != "another")
let samePlace = AtlasSpot.group([v("mu",10,25,nil),v("later",50,25,nil)])
precondition(AtlasSpot.journeys(samePlace,full:[:],starts:startTimes).count == 2)
precondition(AtlasSpot.journeys([],full:[:],starts:[:]).isEmpty)
print("PASS six stops, cross-city identity, separate visits, pin scope, cover fallback")

var countryOnly = mixed
for i in countryOnly.indices {
    countryOnly[i].path = ["台灣"]
    countryOnly[i].scales = [2400000]
}
precondition(AtlasSpot.unassigned(["walk","noGPS"],places:countryOnly) == ["walk","noGPS"])
precondition(AtlasSpot.unassigned(["walk","noGPS"],places:countryOnly + mixed) == ["noGPS"])
precondition(AtlasSpot.pinText(count:2,world:true,journeys:false,cities:false) == "2 國家／地區")
precondition(AtlasSpot.pinText(count:2,world:false,journeys:false,cities:true) == "2 縣市")
precondition(AtlasSpot.pinText(count:1,world:false,journeys:true,cities:false) == "1 趟")
print("PASS incomplete place, missing GPS, recovered city, map units")
