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
    var names = [String:([String],String)]()
    func focus(_ item: AtlasSpot) {
        cancel()
        anchor = item.first.location.coordinate
        let region = item.id.hasPrefix("region:")
        scope = region ? item.path : nil
        levels = item.path.enumerated().map { AtlasLevel(name:$0.element,meters:Double([2400000,450000,110000,30000,6000][min($0.offset,4)])) }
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
    func world() {
        cancel()
        scope = []
        title = "世界足跡"
        camera = .rect(.world)
    }
    func zoom(_ name:String, meters:Double) {
        guard let anchor else { return }
        cancel()
        scope = nil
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
        resolve(point:fix,search:nil,move:true)
    }
    func search() {
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        if !text.isEmpty { resolve(point:nil,search:text,move:true) }
    }
    func moved(_ region: MKCoordinateRegion) {
        viewport = region
        guard camera.positionedByUser else { return }
        cancel()
        levels = []
        scope = region.span.longitudeDelta > 90 ? [] : nil
        if region.span.longitudeDelta > 90 { title = "世界足跡"; return }
        title = "瀏覽地圖"
        resolve(point:CLLocation(latitude:region.center.latitude,longitude:region.center.longitude),search:nil,move:false)
    }
    private func resolve(point: CLLocation?, search:String?, move:Bool) {
        cancel()
        let ticket = generation
        work = Task { [weak self] in
            guard let self else { return }
            do {
                if !move { try await Task.sleep(nanoseconds:850_000_000) }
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
                levels = AtlasLevel.levels(country:p.country,region:p.administrativeArea,county:p.subAdministrativeArea,city:p.locality,district:p.subLocality)
                title = AtlasLevel.initial(levels)?.name ?? search ?? "目前區域"
                if move && search != nil {
                    scope = nil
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
    @State private var history: AtlasSpot?
    @State private var focusedID: String?
    private var visible: [AtlasSpot] {
        if let path = atlas.scope { return AtlasSpot.regions(spots,prefix:path) }
        guard let area = atlas.viewport else { return spots }
        return spots.filter { spot in
            let p = spot.first
            let delta = abs(p.lon-area.center.longitude)
            return abs(p.lat-area.center.latitude) <= area.span.latitudeDelta/2 &&
                min(delta,360-delta) <= area.span.longitudeDelta/2
        }
    }
    private func choose(_ item: AtlasSpot) {
        atlas.focus(item)
        focusedID = item.id.hasPrefix("region:") ? nil : item.id
    }
    private func loadPlaces() async {
        do {
            let visits = try recorder.atlasVisits()
            var list = await AtlasLoader.prepare(visits)
            guard !Task.isCancelled else { return }
            let cache = AtlasNameCache(root:FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("AtlasNames-v1"))
            let missing = list.map { $0.id }.filter { atlas.names[$0] == nil }
            let disk = await Task.detached {
                missing.compactMap { key in cache.read(key).map { (key,$0) } }
            }.value
            try Task.checkCancellation()
            for (key,value) in disk { atlas.names[key] = (value.path,value.label) }
            for i in list.indices {
                if let cached = atlas.names[list[i].id] {
                    list[i].path = cached.0
                    list[i].label = cached.1
                }
            }
            spots = list
            history = nil
            let geocoder = CLGeocoder()
            var pending = Set(list.indices.filter { list[$0].label.isEmpty })
            let lookup = Dictionary(uniqueKeysWithValues:list.indices.map { (list[$0].id,$0) })
            var failures = 0, networkFailures = 0
            while !pending.isEmpty {
                try await Task.sleep(nanoseconds:1_600_000_000)
                let cards = visible
                let shown = cards.compactMap { lookup[$0.id] }
                let page = cards.dropFirst(shelfPage*3).prefix(3).compactMap { lookup[$0.id] }
                guard let i = AtlasNameCache.next(pending:pending,preferred:page,visible:shown) else { break }
                pending.remove(i)
                do {
                let marks = try await geocoder.reverseGeocodeLocation(list[i].first.location,preferredLocale:Locale(identifier:"zh_Hant_TW"))
                try Task.checkCancellation()
                networkFailures = 0
                guard let p = marks.first else { failures += 1; continue }
                let path = AtlasLevel.levels(country:p.country,region:p.administrativeArea,county:p.subAdministrativeArea,city:p.locality,district:p.subLocality).map(\.name)
                let name = p.areasOfInterest?.first ?? p.name ?? path.last ?? list[i].title
                list[i].path = path
                list[i].label = name
                atlas.names[list[i].id] = (path,name)
                spots = list
                try cache.write(AtlasName(path:path,label:name),key:list[i].id)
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
    @FocusState private var editing: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(atlas.title).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.65)
                Spacer()
                TextField("搜尋城市",text:$atlas.query)
                    .focused($editing).submitLabel(.search).onSubmit { atlas.search() }
                    .textFieldStyle(.roundedBorder).frame(maxWidth:165)
                Button { editing = false; atlas.search() } label: { Image(systemName:"magnifyingglass") }
                    .accessibilityLabel("搜尋城市")
            }.padding(.horizontal)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    Button("世界") { atlas.world() }
                    ForEach(atlas.levels) { level in
                        Image(systemName:"chevron.right").font(.caption2)
                        Button(level.name) { atlas.zoom(level.name,meters:level.meters) }
                            .fontWeight(atlas.title == level.name ? .bold : .regular)
                    }
                }.padding(.horizontal)
            }
            if !atlas.message.isEmpty { Text(atlas.message).font(.caption).padding(.horizontal) }
            Map(position:$atlas.camera,interactionModes:[.pan,.zoom]) {
                UserAnnotation()
                ForEach(visible) { item in
                    Annotation("",coordinate:item.first.location.coordinate) {
                        Button { choose(item) } label: {
                            HStack(spacing:2) {
                                Image(systemName:item.cover == nil ? "flag.fill" : "photo.fill")
                                if item.items.count > 1 { Text(String(item.items.count)).font(.caption2.bold()) }
                            }.foregroundStyle(.white).padding(6).background(green,in:Capsule())
                        }.accessibilityLabel(item.title)
                    }
                }
            }
            .onMapCameraChange(frequency:.onEnd) { info in atlas.moved(info.region) }
            .overlay(alignment:.bottom) {
                if let item = visible.first(where:{ $0.id == focusedID }) {
                    Button { history = item } label: {
                        Label("查看 \(item.visits.count) 趟旅程",systemImage:"clock.arrow.circlepath")
                            .padding(8).background(.regularMaterial,in:Capsule())
                    }.padding(.bottom,6)
                }
            }
            AtlasShelf(spots:visible,all:spots,choose:choose,page:$shelfPage)
                .id(revision)
                .onChange(of:atlas.title) { _,_ in shelfPage = 0 }
            .sheet(item:$history) { item in
                AtlasHistory(spot:item) { id in history = nil; showTrip(id) }
            }
            HStack {
                Button { atlas.world() } label: { Label("世界足跡",systemImage:"globe.asia.australia") }
                Spacer()
                Button { atlas.locate() } label: { Label("我的位置",systemImage:"location.fill") }
                Spacer()
                Button(action:album) { Label("我的相簿",systemImage:"photo") }
            }.font(.subheadline).padding(.horizontal).padding(.bottom,8)
        }
        .foregroundStyle(green).tint(green)
        .background(Color(red:1,green:0.98,blue:0.93))
        .environment(\.colorScheme,.light)
        .onAppear { atlas.open() }
        .task(id:revision) { await loadPlaces() }
    }
}
