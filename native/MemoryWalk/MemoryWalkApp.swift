import SwiftUI
import MapKit
import PhotosUI
import Photos
import UIKit
import CoreLocation
import UniformTypeIdentifiers

struct TripExport: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:data) }
}

@main
struct MemoryWalkApp: App {
    @StateObject private var recorder = LocationRecorder()
    @Environment(\.scenePhase) private var phase
    @StateObject private var atlas = CityAtlas()
    private var showingHome: Bool {
        AtlasLevel.home(page:page,active:recorder.activeID,selected:selected)
    }
    @State private var page = 0
    @State private var selected: String?
    @State private var markers: [PhotoMarker] = []
    @State private var mapMarkers: [PhotoMarker] = []
    @State private var unavailableMedia = Set<String>()
    @State private var showCamera = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var photoTrip: String?
    @State private var pendingDelete: String?
    @State private var editingTrips = false
    @State private var selectedDeletes: Set<String> = []
    @State private var confirmBatch = false
    @State private var preview: UIImage?
    @StateObject private var libraryObserver = LibraryObserver()
    @State private var removing: PhotoMarker?
    @State private var thumbnailRevision = 0
    private func syncLibrary() async {
        guard PHPhotoLibrary.authorizationStatus(for:.readWrite) == .authorized else {
            UserDefaults.standard.removeObject(forKey:LibraryDelta.key)
            thumbnailRevision += 1
            preview = nil; showPreview = false; video = nil
            reloadMarkers()
            return
        }
        libraryObserver.start()
        let previous = UserDefaults.standard.data(forKey:LibraryDelta.key)
        do {
            let (deleted, next, reset) = try await LibraryDelta.read(previous)
            guard !Task.isCancelled, PHPhotoLibrary.authorizationStatus(for:.readWrite) == .authorized,
                  UserDefaults.standard.data(forKey:LibraryDelta.key) == previous else { return }
            try recorder.clearDeletedMedia(deleted)
            UserDefaults.standard.set(next,forKey:LibraryDelta.key)
            if reset { exportError = "圖庫變更紀錄不完整，已保留既有標記。" }
            if !deleted.isEmpty {
                preview = nil; showPreview = false
                if let playing = video, deleted.contains(playing.assetID) { video = nil }
            }
            thumbnailRevision += 1
            reloadMarkers()
        } catch {
            if !Task.isCancelled { exportError = "圖庫同步暫停，既有標記已保留。" }
        }
    }
    @State private var reviewTrip: RecordedTrip?
    @State private var noteTrip: RecordedTrip?
    @State private var video: PhotoMarker?
    @State private var showPreview = false
    @State private var busy = false
    @State private var follow = true
    @State private var northUp = false
    @State private var course = RouteCourse()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pure = false
    @State private var correcting: PhotoMarker?
    @State private var latText = ""
    @State private var lonText = ""
    private func followLatest() {
        guard let id = recorder.activeID, let trip, trip.id == id,
              recorder.status == "Recording" else { return }
        if let last = trip.points.last, last.t > (course.lastTime ?? -.infinity) {
            var next = course
            for p in trip.points.suffix(32) where p.t > (course.lastTime ?? -.infinity) {
                next.accept(p)
            }
            course = next
        }
        guard follow, !pure, page == 0, phase == .active,
              let target = course.camera(northUp:northUp) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration:0.38)) { camera = target }
    }
    private func reloadMarkers() {
        do {
            let rows = try trip.map { try recorder.photos($0.id) } ?? []
            let ids = Set(rows.filter { $0.kind != .pin }.map { $0.assetID })
            let available = AtlasLoader.accessible(Array(ids))
            unavailableMedia = ids.subtracting(available)
            markers = rows
            mapMarkers = rows.filter { $0.kind == .pin || available.contains($0.assetID) }
        } catch {
            markers = []; mapMarkers = []; unavailableMedia = []
            exportError = String(describing:error)
        }
    }
    private func importPhotos(_ items: [PhotosPickerItem], tripID: String) async {
        busy = true
        defer { busy = false; photoItems = []; reloadMarkers() }
        do {
            try await PhotoLibrary.authorize()
            for item in items {
                guard let id = item.itemIdentifier, let asset = PhotoLibrary.asset(id), let time = asset.creationDate else { throw PhotoCaptureError.missingAsset }
                try recorder.associatePhoto(tripID:tripID,assetID:id,time:time,location:asset.location)
            }
        } catch { exportError = error.localizedDescription }
    }
    private func viewPhoto(_ marker: PhotoMarker) {
        if marker.assetID.hasPrefix("pin:") { correcting = marker; latText = marker.lat.map { String($0) } ?? ""; lonText = marker.lon.map { String($0) } ?? ""; return }
        if marker.kind == .video { video = marker; return }
        guard let asset = PhotoLibrary.asset(marker.assetID) else { exportError = "照片不可存取，請檢查相簿權限"; return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false
        PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:800,height:800),contentMode:.aspectFit,options:options) { image, info in
            DispatchQueue.main.async {
                if let image { preview = image; showPreview = true }
                else { exportError = "照片預覽不可用" }
            }
        }
    }
    @State private var camera: MapCameraPosition = .automatic
    @State private var document: TripExport?
    @State private var exporting = false
    @State private var exportError: String?
    private var trip: RecordedTrip? {
        recorder.trips.first { $0.id == (recorder.activeID ?? selected) } ?? recorder.trips.first
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing:8) {
                HStack {
                    Text(["拾光足跡","旅程照片","歷史旅程","設定"][page]).font(.title2.bold())
                    Text(BuildIdentity.shortLabel).font(.caption.bold()).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Text(recorder.status == "Recording" ? "記錄中" : recorder.status == "Paused" ? "已暫停" : recorder.status == "Saved" ? "已儲存" : "待命").font(.caption)
                }.padding(.horizontal)
                if showingHome {
                    CityHome(atlas:atlas,recorder:recorder,revision:thumbnailRevision,showTrip:{ id in
                        selected = id; pure = false; camera = .automatic
                    },album:{ page = 1 })
                } else if page == 0 {
                    if pure {
                        GeometryReader { geometry in
                            Canvas { context, size in
                                let points = trip?.points ?? []
                                let coords = points.map { CLLocationCoordinate2D(latitude:$0.lat,longitude:$0.lon) } + mapMarkers.compactMap { m in
                                    guard let lat = m.lat, let lon = m.lon else { return nil }
                                    return CLLocationCoordinate2D(latitude:lat,longitude:lon)
                                }
                                guard let first = coords.first else { return }
                                let xs = coords.map { $0.longitude }, ys = coords.map { $0.latitude }
                                let minX = xs.min() ?? first.longitude, maxX = xs.max() ?? first.longitude
                                let minY = ys.min() ?? first.latitude, maxY = ys.max() ?? first.latitude
                                let scale = min(max(1,size.width-32)/max(0.0001,maxX-minX),max(1,size.height-32)/max(0.0001,maxY-minY))
                                func project(_ lat:Double,_ lon:Double) -> CGPoint {
                                    CGPoint(x:size.width/2+(lon-(minX+maxX)/2)*scale,y:size.height/2-(lat-(minY+maxY)/2)*scale)
                                }
                                var path = Path()
                                for (i,p) in points.enumerated() {
                                    let q = project(p.lat,p.lon)
                                    if i == 0 || p.gap { path.move(to:q) } else { path.addLine(to:q) }
                                }
                                context.stroke(path,with:.color(.blue),lineWidth:3)
                                for m in mapMarkers {
                                    if let lat = m.lat, let lon = m.lon {
                                        let q = project(lat,lon)
                                        context.fill(Path(ellipseIn:CGRect(x:q.x-5,y:q.y-5,width:10,height:10)),with:.color(.orange))
                                    }
                                }
                            }
                        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(uiColor:.secondarySystemBackground))
                    } else {
                    RouteMap(camera:$camera,follow:$follow,northUp:$northUp,
                             live:recorder.activeID != nil,navigation:course,trip:trip,markers:mapMarkers,open:viewPhoto)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                    }

                    HStack {
                        Toggle("純足跡",isOn:$pure)
                        if recorder.activeID != nil && !pure {
                            Toggle("跟隨",isOn:$follow)
                        }
                        if let trip {
                            Button { noteTrip = trip } label: { Label("心得",systemImage:"square.and.pencil") }
                                .disabled(busy)
                        }
                        Button("全圖") { follow = false; camera = .automatic }
                    }.font(.caption).padding(.horizontal)
                    if let trip {
                        JourneyStats(trip:trip,markers:markers,unavailable:unavailableMedia)
                    }
                } else {
                    ScrollView {
                        VStack(alignment:.leading,spacing:12) {
                            if page == 1 {
                        if recorder.activeID == nil {
                            if recorder.trips.isEmpty { Text("尚無旅程，開始記錄後即可加入照片與影片。") }
                            else {
                                Menu("選擇旅程 · " + Date(timeIntervalSince1970:trip?.start ?? 0).formatted()) {
                                    ForEach(recorder.trips) { row in
                                        Button(Date(timeIntervalSince1970:row.start).formatted()) { selected = row.id }
                                    }
                                }
                            }
                        }
                    if let trip {
                        HStack {
                            Button("拍照") {
                                guard UIImagePickerController.isSourceTypeAvailable(.camera) else { exportError = "相機不可用"; return }
                                photoTrip = trip.id; showCamera = true
                            }.disabled(busy)
                            Button("位置標註") {
                                do { try recorder.markCurrentPosition(); reloadMarkers() }
                                catch { exportError = String(describing:error) }
                            }.disabled(recorder.status != "Recording" || busy)
                            PhotosPicker(selection:$photoItems,maxSelectionCount:10,matching:.images) { Text("匯入照片") }.disabled(busy)
                        }
                        if trip.end != nil { Button("比對旅程照片與影片") { reviewTrip = trip } }
                        if !unavailableMedia.isEmpty {
                            Text("有 \(unavailableMedia.count) 項影像待核對，地圖暫不顯示。請檢查相簿權限或點連結圖示重新指定。").font(.caption)
                        }
                        ForEach(markers) { marker in
                            HStack {
                                Button { viewPhoto(marker) } label: {
                                    HStack {
                                        if unavailableMedia.contains(marker.assetID) {
                                            Label("待核對",systemImage:"questionmark.circle").font(.caption)
                                        } else { MarkerThumbnail(assetID:marker.assetID).id(thumbnailRevision) }
                                    Label(Date(timeIntervalSince1970:marker.t).formatted()+" · "+(marker.lat == nil ? "未定位" : marker.method == "time_match" ? "依拍攝時間定位" : marker.method == "manual_pin" ? "手動位置標註" : marker.method == "manual" ? "手動修正" : marker.method == "photo_gps" ? "照片 GPS 定位" : "已定位"),systemImage:marker.assetID.hasPrefix("pin:") ? "mappin" : (marker.kind == .video ? "play.circle" : "camera"))
                                    }
                                }
                                if marker.kind != .pin {
                                    MediaRelink(marker:marker) { id in
                                        try recorder.relink(marker,to:id)
                                        reloadMarkers()
                                    }
                                    Button(role:.destructive) { removing = marker } label: {
                                        Image(systemName:"minus.circle").accessibilityLabel("從此旅程移除")
                                    }
                                }
                                Button("修正位置") {
                                    correcting = marker; latText = marker.lat.map { String($0) } ?? ""; lonText = marker.lon.map { String($0) } ?? ""
                                }
                            }
                        }
                    }

                            } else if page == 2 {
                    Divider()
                    HStack {
                        Text("歷史旅程").font(.headline)
                        Spacer()
                        Button(editingTrips ? "完成" : "編輯") { editingTrips.toggle(); selectedDeletes.removeAll() }.disabled(busy)
                    }
                    if editingTrips {
                        Button("刪除選取的 \(selectedDeletes.count) 筆",role:.destructive) { confirmBatch = true }.disabled(selectedDeletes.isEmpty || busy)
                    }
                    ForEach(recorder.trips) { row in
                        HStack {
                            if editingTrips && row.end != nil {
                                Button {
                                    if selectedDeletes.contains(row.id) { selectedDeletes.remove(row.id) } else { selectedDeletes.insert(row.id) }
                                } label: { Image(systemName:selectedDeletes.contains(row.id) ? "checkmark.circle.fill" : "circle") }
                            }
                            Button {
                                selected = row.id; camera = .automatic; page = 0
                            } label: {
                                Text(journeyRow(row))
                            }.disabled(recorder.activeID != nil)
                            Spacer()
                            if !editingTrips {
                                Button { noteTrip = row } label: {
                                    Image(systemName:"square.and.pencil").frame(width:40,height:40)
                                }.accessibilityLabel("旅程心得").disabled(busy)
                            }
                            Button(role:.destructive) { pendingDelete = row.id } label: { Image(systemName:"trash") }.disabled(row.end == nil || busy)
                        }
                    }

                            } else {
                                WalkBackupPanel(recorder:recorder) {
                                    reloadMarkers()
                                    thumbnailRevision += 1
                                }
                                Text("定位權限："+recorder.permission)
                                GroupBox("關於拾光足跡") {
                                    VStack(alignment:.leading,spacing:6) {
                                        HangSummaryLabel()
                                        Text("產品版本："+BuildIdentity.value("CFBundleShortVersionString"))
                                        Text("開發版本："+BuildIdentity.value("MWRelease"))
                                        Text("Build："+BuildIdentity.value("CFBundleVersion"))
                                        Text("Git："+BuildIdentity.value("MWGitCommit")).textSelection(.enabled)
                                        Text("建置時間："+BuildIdentity.value("MWBuildTime"))
                                    }.font(.caption).frame(maxWidth:.infinity,alignment:.leading)
                                }
                    if let trip {
                        TripClock(trip:trip,diagnostic:true)
                        Text("定位中斷標記：\(trip.points.filter { $0.gap }.count)")
                        if let p = trip.points.last {
                            Text("最後定位："+Date(timeIntervalSince1970:p.t).formatted(date:.omitted,time:.standard))
                            Text(String(format:"水平精度：%.1f m",p.accuracy)).foregroundStyle(p.accuracy > 50 ? Color.orange : Color.primary)
                            if trip.end == nil {
                                TimelineView(.periodic(from:.now,by:1)) { context in
                                    Text("距最後定位：\(Int(max(0,context.date.timeIntervalSince1970-p.t))) 秒")
                                }
                            }
                        } else { Text("尚無已儲存 GPS 點") }
                    }

                    if recorder.permission != "永遠允許" {
                        Button("允許定位") { recorder.requestPermission() }
                        Button("允許背景定位") { recorder.requestAlwaysPermission() }
                    }
                    Button("匯出 GPS 診斷 JSON") {
                        recorder.refresh()
                        guard recorder.readError == nil else { return }
                        do {
                            document = TripExport(data:try JSONEncoder().encode(recorder.trips))
                            exporting = true
                        } catch { exportError = error.localizedDescription }
                    }

                            }
                        }.padding()
                    }
                }
                if let error = recorder.readError { Text(error).foregroundStyle(.red).font(.caption) }
                if let exportError { Text(exportError).foregroundStyle(.red).font(.caption) }
            }
            .safeAreaInset(edge:.bottom) {
                VStack(spacing:8) {
                    HStack {
                        if recorder.status == "Recording" {
                            Button("暫停記錄") { recorder.pause() }.buttonStyle(.borderedProminent)
                        } else {
                            Button(recorder.activeID == nil ? "開始記錄" : "繼續記錄") {
                                let starting = recorder.activeID == nil
                                recorder.startOrResume()
                                guard recorder.status == "Recording" else { return }
                                if starting {
                                    course = RouteCourse()
                                    northUp = false
                                    follow = true
                                    pure = false
                                    camera = .automatic
                                }
                                page = 0
                            }.buttonStyle(.borderedProminent)
                        }
                        if !showingHome {
                        Button("結束並儲存") {
                            guard let id = recorder.activeID else { return }
                            recorder.stop()
                            guard recorder.activeID == nil else { return }
                            camera = .automatic
                            course = RouteCourse()
                            selected = id
                            reviewTrip = recorder.trips.first { $0.id == id && $0.end != nil }
                        }.buttonStyle(.bordered).disabled(recorder.activeID == nil)
                        }
                    }
                    HStack {
                        Button { selected = nil; page = 0 } label: { Label("足跡",systemImage:"map") }
                        Spacer()
                        Button { page = 1 } label: { Label("照片",systemImage:"photo") }
                        Spacer()
                        Button {
                            guard let trip, UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
                            photoTrip = trip.id; showCamera = true
                        } label: { Image(systemName:"camera.fill").font(.title2).padding(10).background(Color.accentColor,in:Circle()).foregroundStyle(.white).accessibilityLabel("拍照") }.disabled(showingHome || busy || trip == nil)
                        Spacer()
                        Button { page = 2 } label: { Label("旅程",systemImage:"clock") }
                        Spacer()
                        Button { page = 3 } label: { Label("設定",systemImage:"gearshape") }
                    }.labelStyle(.iconOnly).padding(.horizontal)
                    if !showingHome {
                    Button("位置標註") {
                        do { try recorder.markCurrentPosition(); reloadMarkers() }
                        catch { exportError = String(describing:error) }
                    }.disabled(recorder.status != "Recording" || busy)
                    }
                }.padding(8).frame(maxWidth:.infinity).background(.regularMaterial)
            }
            .onAppear { _ = HangSummary.shared }
            .task(id:trip?.id) { reloadMarkers(); await syncLibrary() }
            .task(id:libraryObserver.generation) {
                if libraryObserver.generation > 0 { await syncLibrary() }
            }
            .confirmationDialog("僅從這趟旅程移除？",isPresented:Binding(get:{removing != nil},set:{if !$0 { removing = nil }}),presenting:removing) { item in
                Button("移除並排除自動加入",role:.destructive) {
                    do { try recorder.exclude(item); reloadMarkers() }
                    catch { exportError = "無法移除影像，請重新確認。" }
                }
                Button("取消",role:.cancel) {}
            } message: { _ in Text("手機原檔、其他旅程與 GPS 軌跡均保留。") }
            .onChange(of:recorder.lastFix) { _,_ in followLatest() }
            .onChange(of:follow) { _, enabled in if enabled { followLatest() } }
            .onChange(of:northUp) { _,_ in followLatest() }
            .onChange(of:pure) { _, enabled in if !enabled { followLatest() } }
            .onChange(of:page) { _, new in if new == 0 { followLatest() } }
            .sheet(item:$noteTrip,onDismiss:{ thumbnailRevision += 1 }) { item in
                TripMediaReview(trip:item,recorder:recorder,includeMedia:false)
            }
            .sheet(item:$reviewTrip,onDismiss:{ thumbnailRevision += 1; reloadMarkers(); Task { await syncLibrary() } }) { saved in
                TripMediaReview(trip:saved,recorder:recorder)
            }
            .sheet(item:$video) { marker in TripVideo(marker:marker) }
            .sheet(item:$correcting) { marker in
                MarkerPositionEditor(marker:marker, fallback:trip?.points.last.map { CLLocationCoordinate2D(latitude:$0.lat,longitude:$0.lon) }) { coordinate in
                    do { try recorder.correctMarker(marker,coordinate:coordinate); reloadMarkers(); correcting = nil; return true }
                    catch { exportError = String(describing:error); return false }
                }
            }
            .onChange(of:photoItems) { _,items in
                guard !items.isEmpty, let id = trip?.id else { return }
                Task { await importPhotos(items,tripID:id) }
            }
            .fullScreenCover(isPresented:$showCamera) {
                NativeCamera { image,time,reliable in
                    showCamera = false
                    guard let image, let id = photoTrip else { return }
                    busy = true
                    Task {
                        defer { busy = false; reloadMarkers() }
                        do {
                            let assetID = try await PhotoLibrary.save(image,time:time)
                            // Only EXIF-derived capture time may be matched.
                            try recorder.associatePhoto(tripID:id,assetID:assetID,time:time,location:nil,allowTimeMatch:reliable)
                        } catch { exportError = error.localizedDescription }
                    }
                }.ignoresSafeArea()
            }
            .sheet(isPresented:$showPreview) {
                if let preview { Image(uiImage:preview).resizable().scaledToFit().padding() }
            }
            .alert("永久刪除選取旅程？",isPresented:$confirmBatch) {
                Button("刪除",role:.destructive) {
                    do {
                        try recorder.deleteTrips(selectedDeletes)
                        if let selected, selectedDeletes.contains(selected) { self.selected = nil }
                        selectedDeletes.removeAll(); editingTrips = false; reloadMarkers()
                    } catch { exportError = String(describing:error) }
                }
                Button("取消",role:.cancel) {}
            } message: { Text("原始相簿照片不會刪除。") }
            .confirmationDialog("永久刪除此旅程？原始相簿照片不會刪除。",isPresented:Binding(get:{pendingDelete != nil},set:{if !$0 { pendingDelete = nil }}),titleVisibility:.visible) {
                Button("刪除旅程",role:.destructive) {
                    if let id = pendingDelete {
                        do { try recorder.deleteTrip(id); if selected == id { selected = nil }; reloadMarkers() }
                        catch { exportError = String(describing:error) }
                    }
                    pendingDelete = nil
                }
                Button("取消",role:.cancel) { pendingDelete = nil }
            }
            .onChange(of:phase) { _,new in if new == .active { if recorder.activeID == nil { recorder.refresh() } else { followLatest() }; Task { await syncLibrary() } } }
            .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"MemoryWalk-native-diagnostics") { result in
                if case .failure(let error) = result { exportError = error.localizedDescription }
            }
        }
    }
}

struct MarkerThumbnail: View {
    let assetID: String
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?
    var body: some View {
        Group {
            if let image { Image(uiImage:image).resizable().scaledToFill() }
            else { Image(systemName:assetID.hasPrefix("pin:") ? "mappin" : "photo").frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.secondary.opacity(0.12)) }
        }.frame(width:72,height:72).clipped().clipShape(RoundedRectangle(cornerRadius:8))
        .task(id:assetID) {
            image = nil
            guard !assetID.hasPrefix("pin:"), let asset = PhotoLibrary.asset(assetID) else { return }
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .opportunistic
            request = PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:216,height:216),contentMode:.aspectFill,options:options) { result,_ in
                DispatchQueue.main.async { if let result { image = result } }
            }
        }
        .onDisappear { if let request { PHImageManager.default().cancelImageRequest(request) }; request = nil }
    }
}

private struct MarkerPositionEditor: View {
    let marker: PhotoMarker
    let fallback: CLLocationCoordinate2D?
    let save: (CLLocationCoordinate2D) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition = .automatic
    @State private var center: CLLocationCoordinate2D?
    @State private var failed = false
    var body: some View {
        VStack(spacing:12) {
            Text("修正位置").font(.headline)
            Text("移動地圖，將中央圖釘對準正確位置").font(.caption)
            Map(position:$position) {}
                .onMapCameraChange(frequency:.continuous) { context in center = context.region.center }
                .overlay {
                    Image(systemName:"mappin.circle.fill").font(.largeTitle).foregroundStyle(.red).allowsHitTesting(false)
                }
            if let center { Text(String(format:"%.6f, %.6f",center.latitude,center.longitude)).font(.caption.monospacedDigit()) }
            if failed { Text("儲存失敗，請確認位置").foregroundStyle(.red) }
            HStack {
                Button("取消") { dismiss() }.buttonStyle(.bordered)
                Button("確認新位置") {
                    guard let center, CLLocationCoordinate2DIsValid(center) else { return }
                    failed = !save(center)
                }.buttonStyle(.borderedProminent).disabled(center == nil)
            }
        }.padding()
        .onAppear {
            let initial: CLLocationCoordinate2D?
            if let lat = marker.lat, let lon = marker.lon { initial = CLLocationCoordinate2D(latitude:lat,longitude:lon) }
            else { initial = fallback }
            if let initial {
                center = initial
                position = .region(MKCoordinateRegion(center:initial,latitudinalMeters:300,longitudinalMeters:300))
            }
        }
    }
}

private enum BuildIdentity {
    static func value(_ key: String) -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey:key) as? String,
              !value.isEmpty, !value.contains("$(") else { return "未提供" }
        return value
    }
    static var shortLabel: String {
        "V"+value("CFBundleShortVersionString")+" "+value("MWRelease")+"\nBuild "+value("CFBundleVersion")
    }
}

private func journeyRow(_ row: RecordedTrip) -> String {
    let name = JourneyStyle.read(row.id).name
    let date = Date(timeIntervalSince1970:row.start).formatted()
    let km = String(format:"%.2f km",row.distance/1000)
    let seconds = Int(max(0,(row.end ?? Date().timeIntervalSince1970)-row.start))
    return [name,date,km,"\(seconds) 秒","\(row.points.count) 點"].filter { !$0.isEmpty }.joined(separator:" · ")
}

private struct JourneyStats: View {
    let trip: RecordedTrip
    let markers: [PhotoMarker]
    let unavailable: Set<String>
    private func count(_ kind:MarkerKind) -> String {
        String(markers.filter { $0.kind == kind && !unavailable.contains($0.assetID) }.count)
    }
    var body: some View {
        if trip.end != nil {
            let name = JourneyStyle.read(trip.id).name
            HStack {
                Text(name.isEmpty ? Date(timeIntervalSince1970:trip.start).formatted() : name).lineLimit(1)
                Spacer()
                Label(count(.photo),systemImage:"photo")
                Label(count(.video),systemImage:"video")
            }.font(.caption).padding(.horizontal)
        }
        TripClock(trip:trip,diagnostic:false)
    }
}

private struct TripClock: View {
    let trip: RecordedTrip
    let diagnostic: Bool
    var body: some View {
        let km = trip.distance/1000
        if let end = trip.end {
            label(end, km)
        } else {
            TimelineView(.periodic(from:.now,by:1)) { context in
                label(context.date.timeIntervalSince1970, km)
            }
        }
    }
    private func label(_ time:Double,_ km:Double) -> some View {
        let elapsed = max(0,time-trip.start)
        let seconds = Int(elapsed)
        let value = diagnostic
            ? String(format:"%.2f km · %.0f 秒 · %d 點",km,elapsed,trip.points.count)
            : String(format:"%.2f km · %02d:%02d",km,seconds/60,seconds%60)
        return Text(value).font(.headline)
    }
}
