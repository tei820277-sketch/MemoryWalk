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
        title = "世界足跡"
        camera = .rect(.world)
    }
    func zoom(_ name:String, meters:Double) {
        guard let anchor else { return }
        cancel()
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
        guard camera.positionedByUser else { return }
        cancel()
        levels = []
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
    let trips: [RecordedTrip]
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
                ForEach(trips) { trip in
                    if let p = trip.points.first, trip.end != nil {
                        Annotation("",coordinate:CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon)) {
                            Button { showTrip(trip.id) } label: {
                                Image(systemName:"flag.fill").foregroundStyle(.red).padding(7).background(.white,in:Circle())
                            }.accessibilityLabel("開啟旅程 " + Date(timeIntervalSince1970:trip.start).formatted())
                        }
                    }
                }
            }
            .onMapCameraChange(frequency:.onEnd) { info in atlas.moved(info.region) }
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
    }
}
