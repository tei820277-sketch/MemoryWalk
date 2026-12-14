import SwiftUI
import MapKit
import CoreLocation

@MainActor final class CityAtlas: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var camera: MapCameraPosition = .rect(.world)
    @Published var levels = [AtlasLevel]()
    @Published var title = "世界足跡"
    @Published var message = ""
    @Published var query = ""
    private let gps = CLLocationManager()
    private let coder = CLGeocoder()
    @Published var scope: [String]? = []
    @Published var viewport: MKCoordinateRegion?
    var names = [String:AtlasName]()
    func focus(_ item: AtlasSpot) {
        cancel()
        anchor = item.first.location.coordinate
        let region = item.id.hasPrefix("region:")
        scope = region ? item.path : nil
        levels = zip(item.path,item.scales).map { AtlasLevel(name:$0.0,meters:$0.1) }
        title = item.title
        let meters = region ? levels.last?.meters ?? 30000 : 700
        camera = .region(MKCoordinateRegion(center:item.first.location.coordinate,latitudinalMeters:meters,longitudinalMeters:meters))
    }
    private var anchor: CLLocationCoordinate2D?
    private var launched = false
    private var waiting = false
    private var generation = 0
    private var work: Task<Void,Never>?
    private let cache = "atlas.lastCity.v1"

    func open() {
        guard !launched else { return }
        launched = true
        if let saved = UserDefaults.standard.array(forKey:cache) as? [Double], saved.count == 2 {
            let point = CLLocationCoordinate2D(latitude:saved[0],longitude:saved[1])
            if CLLocationCoordinate2DIsValid(point) {
                anchor = point
                zoom("上次定位區域",meters:30000)
            }
        }
        gps.desiredAccuracy = kCLLocationAccuracyHundredMeters
        gps.delegate = self
        locate()
    }
    private func cancel() {
        generation += 1
        waiting = false
        work?.cancel()
        coder.cancelGeocode()
        message = ""
    }
    func world(_ point: CLLocationCoordinate2D? = nil) {
        cancel()
        scope = []
        title = "世界足跡"
        levels = []
        let center = point ?? anchor ?? CLLocationCoordinate2D(latitude:23.5,longitude:121)
        camera = .region(MKCoordinateRegion(center:center,span:MKCoordinateSpan(latitudeDelta:110,longitudeDelta:350)))
    }
    func zoom(_ name:String, meters:Double) {
        guard let anchor else { return }
        cancel()
        if let i = levels.firstIndex(where:{ $0.name == name }) {
            levels = Array(levels.prefix(i+1))
            scope = levels.map { $0.name }
        } else {
            levels = []
            scope = nil
        }
        title = name
        camera = .region(MKCoordinateRegion(center:anchor,latitudinalMeters:meters,longitudinalMeters:meters))
    }
    func locate() {
        cancel()
        waiting = true
        message = "正在取得城市位置…"
        if gps.authorizationStatus == .notDetermined { gps.requestWhenInUseAuthorization() }
        else { request() }
    }
    private func request() {
        guard waiting else { return }
        switch gps.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: gps.requestLocation()
        case .notDetermined: break
        default: waiting = false; message = "未允許定位，可搜尋城市或在設定開啟定位。"
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { request() }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard waiting else { return }
        waiting = false
        message = "定位失敗，保留目前地圖。可搜尋城市或重試。"
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard waiting else { return }
        waiting = false
        guard let fix = locations.last, CLLocationCoordinate2DIsValid(fix.coordinate),
              AtlasLevel.usable(age:-fix.timestamp.timeIntervalSinceNow,accuracy:fix.horizontalAccuracy) else {
            message = "定位資料不可靠，請重試或搜尋城市。"; return
        }
        let c = fix.coordinate
        UserDefaults.standard.set([(c.latitude*100).rounded()/100,(c.longitude*100).rounded()/100],forKey:cache)
        anchor = c
        levels = []
        zoom("目前位置",meters:30000)
        resolve(point:fix,search:nil)
    }
    func search() {
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        if !text.isEmpty { resolve(point:nil,search:text) }
    }
    func moved(_ region: MKCoordinateRegion) {
        viewport = region
        // A camera gesture changes only the viewport, never the selected region.
    }
    private func resolve(point: CLLocation?, search:String?) {
        cancel()
        let ticket = generation
        work = Task { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                let marks: [CLPlacemark]
                if let point { marks = try await coder.reverseGeocodeLocation(point,preferredLocale:Locale(identifier:"zh_Hant_TW")) }
                else if let search { marks = try await coder.geocodeAddressString(search) }
                else { return }
                guard generation == ticket, !Task.isCancelled else { return }
                guard let p = marks.first, let coordinate = (point ?? p.location)?.coordinate else {
                    message = "找不到地點，請輸入完整地名。"; return
                }
                anchor = coordinate
                levels = AtlasLevel.route(AtlasLevel.levels(country:p.country,region:p.administrativeArea,county:p.subAdministrativeArea,city:p.locality,district:p.subLocality))
                scope = p.country != nil && !levels.isEmpty ? levels.map { $0.name } : nil
                title = scope == nil ? "目前區域" : (levels.last?.name ?? "目前區域")
                if search != nil {
                    camera = .region(MKCoordinateRegion(center:coordinate,latitudinalMeters:30000,longitudinalMeters:30000))
                    query = ""
                }
            } catch {
                if generation == ticket && !Task.isCancelled { message = "暫時無法取得地名，保留目前地圖。" }
            }
        }
    }
}

struct CityHome: View {
    @ObservedObject var atlas: CityAtlas
    let recorder: LocationRecorder
    let revision: Int
    @State private var shelfPage = 0
    @State private var spots = [AtlasSpot]()
    @State private var editor: AtlasSpot?
    @State private var searching = false
    @State private var starts = [String:Double]()
    @State private var distances = [String:Double]()
    @State private var complete = [String:[AtlasVisit]]()
    @State private var styles = [String:JourneyStyle]()
    private var isCity: Bool {
        atlas.scope == nil || (atlas.scope?.isEmpty == false && atlas.levels.last?.meters == 30000)
    }
    private func cards(_ places:[AtlasSpot]) -> [AtlasSpot] {
        AtlasSpot.journeys(places,full:complete,starts:starts).map { source in
            var card = source
            let id = source.first.trip
            if let style = styles[id] {
                if !style.name.isEmpty { card.label = style.name }
                card.preferredCover = style.cover
            }
            let day = Date(timeIntervalSince1970:starts[id] ?? source.first.date)
            let date = day.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
            let km = String(format:"%.2f km",(distances[id] ?? 0)/1000)
            card.summary = date + " · " + km
            return card
        }
    }
    private var pending: [UnassignedJourney] {
        let ids = AtlasSpot.unassigned(Set(starts.keys),places:spots)
        return ids.sorted { a,b in
            let x = starts[a] ?? 0, y = starts[b] ?? 0
            return x == y ? a < b : x > y
        }.map { id in
            UnassignedJourney(id:id,name:styles[id]?.name ?? "",start:starts[id] ?? 0)
        }
    }
    private var visible: [AtlasSpot] {
        if let path = atlas.scope {
            if isCity { return cards(spots.filter { $0.path.starts(with:path) }) }
            return AtlasSpot.regions(spots,prefix:path).filter { $0.id.hasPrefix("region:") }
        }
        guard let area = atlas.viewport else { return cards(spots) }
        return cards(spots.filter { spot in
            let p = spot.first
            let delta = abs(p.lon-area.center.longitude)
            return abs(p.lat-area.center.latitude) <= area.span.latitudeDelta/2 &&
                min(delta,360-delta) <= area.span.longitudeDelta/2
        })
    }
    private struct Pin: Identifiable {
        let id: String
        var entries: [AtlasSpot]
    }
    // Visual grouping only. Never merge trip IDs or persisted locations.
    private func pins(_ size:CGSize) -> [Pin] {
        var groups = [Pin]()
        var buckets = [String:Int]()
        let region = atlas.viewport
        for spot in visible {
            var key = spot.id
            if let r = region, r.span.longitudeDelta > 0, r.span.latitudeDelta > 0 {
                var dx = spot.pin.lon - r.center.longitude
                if dx > 180 { dx -= 360 }
                if dx < -180 { dx += 360 }
                let x = dx / r.span.longitudeDelta * Double(size.width)
                let y = (spot.pin.lat-r.center.latitude) / r.span.latitudeDelta * Double(size.height)
                key = "\((x/62).rounded() + 0):\((y/48).rounded() + 0)"
            }
            if let i = buckets[key] { groups[i].entries.append(spot) }
            else {
                buckets[key] = groups.count
                groups.append(Pin(id:key,entries:[spot]))
            }
        }
        return groups
    }
    private func pinText(_ pin:Pin) -> String {
        AtlasSpot.pinText(count:pin.entries.count,world:atlas.scope?.isEmpty == true,
                          journeys:isCity,cities:pin.entries.allSatisfy { $0.scales.last == 30000 })
    }
    private func showWorld() {
        shelfPage = 0
        atlas.world(spots.first?.first.location.coordinate)
    }
    private func choose(_ item: AtlasSpot) {
        if let trip = item.tripID {
            showTrip(trip)
            return
        }
        atlas.focus(item)
        shelfPage = 0
    }
    private func loadPlaces() async {
        do {
            let media = try recorder.atlasVisits()
            let journeys = recorder.trips.filter { $0.end != nil }
            let (visits, lengths) = await Task.detached(priority:.userInitiated) {
                let byTrip = Dictionary(grouping:media,by:{ $0.trip })
                var hints = [AtlasVisit]()
                var meters = [String:Double]()
                for trip in journeys {
                    hints.append(contentsOf:trip.atlasEvidence(byTrip[trip.id] ?? []))
                    meters[trip.id] = trip.distance
                }
                return (hints,meters)
            }.value
            guard !Task.isCancelled else { return }
            let places = await AtlasLoader.prepare(visits)
            guard !Task.isCancelled else { return }
            let cardIndex = await Task.detached {
                AtlasSpot.cardItems(places,media:media) { AtlasLoader.accessible($0) }
            }.value
            var list = places
            guard !Task.isCancelled else { return }
            let root = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            let legacy = AtlasNameCache(root:root.appendingPathComponent("AtlasNames-v1"))
            let cache = AtlasNameCache(root:root.appendingPathComponent("AtlasNames-v2"))
            let missing = list.map { $0.id }.filter { atlas.names[$0] == nil }
            let disk = await Task.detached {
                missing.compactMap { key in (cache.read(key) ?? legacy.read(key)).map { (key,$0) } }
            }.value
            try Task.checkCancellation()
            for (key,value) in disk { atlas.names[key] = value }
            for i in list.indices {
                if let cached = atlas.names[list[i].id] {
                    if let scales = cached.scales {
                        list[i].path = cached.path
                        list[i].scales = scales
                        list[i].address = cached.address ?? cached.path
                        list[i].label = cached.label
                    } else {
                        list[i].address = cached.path
                        list[i].label = AtlasLevel.place([cached.label],address:cached.path)
                        if let first = cached.path.first, ["台灣","臺灣"].contains(first) {
                            let route = AtlasLevel.route(cached.path.map { AtlasLevel(name:$0,meters:30000) })
                            list[i].path = route.map { $0.name }
                            list[i].scales = route.map { $0.meters }
                        }
                    }
                }
            }
            starts = Dictionary(uniqueKeysWithValues:journeys.map { ($0.id,$0.start) })
            distances = lengths
            complete = cardIndex
            styles = Dictionary(uniqueKeysWithValues:starts.keys.map { ($0,JourneyStyle.read($0)) })
            spots = list

            let geocoder = CLGeocoder()
            var pending = Set(list.indices.filter { atlas.names[list[$0].id]?.scales?.last != 30000 })
            let lookup = Dictionary(uniqueKeysWithValues:list.indices.map { (list[$0].id,$0) })
            var failures = 0, networkFailures = 0
            while !pending.isEmpty {
                try await Task.sleep(nanoseconds:1_600_000_000)
                let cards = isCity ? spots : visible
                let shown = cards.compactMap { lookup[$0.id] }
                let page = cards.dropFirst(shelfPage*3).prefix(3).compactMap { lookup[$0.id] }
                guard let i = AtlasNameCache.next(pending:pending,preferred:page,visible:shown) else { break }
                pending.remove(i)
                do {
                let marks = try await geocoder.reverseGeocodeLocation(list[i].first.location,preferredLocale:Locale(identifier:"zh_Hant_TW"))
                try Task.checkCancellation()
                networkFailures = 0
                guard let p = marks.first else { failures += 1; continue }
                let fields = AtlasLevel.levels(country:p.country,region:p.administrativeArea,county:p.subAdministrativeArea,city:p.locality,district:p.subLocality)
                let route = AtlasLevel.route(fields)
                guard let country = p.country, !country.isEmpty, !route.isEmpty else { failures += 1; continue }
                let address = fields.map { $0.name }
                let street = p.thoroughfare.map { $0 + (p.subThoroughfare ?? "") }
                let name = AtlasLevel.place((p.areasOfInterest ?? []).map { Optional($0) } + [street,p.name],address:address)
                list[i].path = route.map { $0.name }
                list[i].scales = route.map { $0.meters }
                list[i].address = address
                list[i].label = name
                spots = list
                let entry = AtlasName(path:list[i].path,label:name,scales:list[i].scales,address:address)
                atlas.names[list[i].id] = entry
                try cache.write(entry,key:list[i].id)
                } catch {
                    try Task.checkCancellation()
                    failures += 1
                    networkFailures = (error as? CLError)?.code == .network ? networkFailures+1 : 0
                    if networkFailures >= 2 { break }
                }
            }
            if failures > 0 { atlas.message = "部分地名未能取得或快取，已保留現有地圖。" }
        } catch {
            if !Task.isCancelled { atlas.message = "部分地點未能載入，暫以現有資料顯示。" }
        }
    }
    let showTrip: (String) -> Void
    let album: () -> Void
    private let green = Color(red:0.08,green:0.32,blue:0.22)
    private func submitCity() {
        guard !atlas.query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        editing = false
        searching = false
        atlas.search()
    }
    @FocusState private var editing: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                if searching {
                    TextField("搜尋城市",text:$atlas.query)
                        .focused($editing).submitLabel(.search)
                        .onSubmit { submitCity() }
                        .textFieldStyle(.roundedBorder)
                        .onAppear { editing = true }
                    Button("取消") { atlas.query = ""; searching = false }
                } else {
                    if isCity { Image(systemName:"mappin.and.ellipse") }
                    Text(atlas.title).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    Spacer()
                }
                Button {
                    if searching { submitCity() } else { searching = true }
                } label: { Image(systemName:"magnifyingglass").frame(width:44,height:44) }
                    .accessibilityLabel("搜尋城市")
            }.padding(.horizontal)
            ScrollViewReader { reader in
                ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    Button("世界") { showWorld() }
                    ForEach(atlas.levels) { level in
                        Image(systemName:"chevron.right").font(.caption2)
                        Button(level.name) { atlas.zoom(level.name,meters:level.meters) }
                            .fontWeight(atlas.title == level.name ? .bold : .regular).id(level.id)
                    }
                }.padding(.horizontal)
                }
                .onChange(of:atlas.levels) { _,levels in
                    if let last = levels.last { reader.scrollTo(last.id,anchor:.trailing) }
                }
            }
            if !atlas.message.isEmpty { Text(atlas.message).font(.caption).padding(.horizontal) }
            GeometryReader { proxy in
                Map(position:$atlas.camera,interactionModes:[.pan,.zoom]) {
                    UserAnnotation()
                    ForEach(pins(proxy.size)) { pin in
                        let item = pin.entries[0]
                        Annotation("",coordinate:item.pin.location.coordinate) {
                            if pin.entries.count == 1 {
                                Button { choose(item) } label: {
                                    HStack(spacing:2) {
                                        Image(systemName:item.cover == nil ? "flag.fill" : "photo.fill")
                                        Text(pinText(pin)).font(.caption2.bold())
                                    }.foregroundStyle(.white).padding(6).background(green,in:Capsule())
                                }.accessibilityLabel(item.title + " " + pinText(pin))
                            } else {
                                Menu {
                                    ForEach(pin.entries) { entry in
                                        Button("\(entry.title) · \(entry.subtitle)") { choose(entry) }
                                    }
                                } label: {
                                    Label(pinText(pin),systemImage:"square.stack.3d.up.fill")
                                        .font(.caption.bold()).foregroundStyle(.white).padding(8).background(green,in:Capsule())
                                }.accessibilityLabel(pinText(pin))
                            }
                        }
                    }
                }
                .onMapCameraChange(frequency:.onEnd) { info in
                    atlas.moved(info.region)
                }
            }
            AtlasShelf(spots:visible,pendingTrips:pending,openTrip:showTrip,isCity:isCity,edit:{ editor = $0 },choose:choose,page:$shelfPage)
                .id(revision)
                .onChange(of:atlas.title) { _,_ in shelfPage = 0 }
                .sheet(item:$editor) { item in
                    JourneyEditor(card:item) { style in
                        if let id = item.tripID { styles[id] = style }
                    }
                }
            HStack {
                Button { showWorld() } label: { Label("世界足跡",systemImage:"globe.asia.australia") }
                Spacer()
                Button { atlas.locate() } label: { Label("我的位置",systemImage:"location.fill") }
                Spacer()
                Button(action:album) { Label("我的相簿",systemImage:"photo") }
            }.font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal).padding(.bottom,8)
        }
        .foregroundStyle(green).tint(green)
        .background(Color(red:1,green:0.98,blue:0.93))
        .environment(\.colorScheme,.light)
        .onAppear { atlas.open() }
        .task(id:revision) { await loadPlaces() }
    }
}
