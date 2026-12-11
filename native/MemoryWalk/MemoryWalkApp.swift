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
    @State private var selected: String?
    @State private var markers: [PhotoMarker] = []
    @State private var showCamera = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var photoTrip: String?
    @State private var pendingDelete: String?
    @State private var preview: UIImage?
    @State private var showPreview = false
    @State private var busy = false
    private func reloadMarkers() {
        do { markers = try trip.map { try recorder.photos($0.id) } ?? [] }
        catch { markers = []; exportError = String(describing:error) }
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
    private func segments(_ points: [RecordedFix]) -> [[CLLocationCoordinate2D]] {
        var result: [[CLLocationCoordinate2D]] = []
        for p in points {
            if result.isEmpty || p.gap { result.append([]) }
            result[result.count-1].append(CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon))
        }
        return result
    }
    var body: some Scene {
        WindowGroup {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Text("拾光足跡").font(.largeTitle.bold())
                    Text(recorder.status == "Recording" ? "記錄中" : recorder.status == "Ready" ? "待命" : recorder.status == "Saved" ? "已儲存" : recorder.status).font(.headline)
                    Text("定位權限："+recorder.permission)
                    if let error = recorder.readError { Text(error).foregroundStyle(.red) }
                    Map(position:$camera) {
                        if let trip {
                            ForEach(Array(segments(trip.points).enumerated()),id:\.offset) { item in
                                if item.element.count > 1 { MapPolyline(coordinates:item.element).stroke(.blue,lineWidth:5) }
                            }
                            if let p = trip.points.last {
                                Marker("最後定位",coordinate:CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon))
                            }
                        }
                        ForEach(markers) { marker in
                            if let lat = marker.lat, let lon = marker.lon {
                                Annotation("照片",coordinate:CLLocationCoordinate2D(latitude:lat,longitude:lon)) {
                                    Button { viewPhoto(marker) } label: { Image(systemName:"camera.fill").padding(8).background(.yellow,in:Circle()) }
                                }
                            }
                        }
                    }.frame(height:280)
                    Button("顯示完整路線") { camera = .automatic }
                    if let trip {
                        TimelineView(.periodic(from:.now,by:1)) { context in
                            let elapsed = max(0,(trip.end ?? context.date.timeIntervalSince1970)-trip.start)
                            Text(String(format:"%.2f km · %.0f 秒 · %d 點",trip.distance/1000,elapsed,trip.points.count)).font(.headline)
                        }
                        Text("定位中斷標記：\(trip.points.filter { $0.gap }.count)")
                        if let p = trip.points.last {
                            Text("最後定位："+Date(timeIntervalSince1970:p.t).formatted(date:.omitted,time:.standard))
                            Text(String(format:"水平精度：%.1f m",p.accuracy))
                            TimelineView(.periodic(from:.now,by:1)) { context in
                                if trip.end == nil { Text("距最後定位：\(Int(max(0,context.date.timeIntervalSince1970-p.t))) 秒") }
                            }
                        } else { Text("尚無已儲存 GPS 點") }
                    }
                    if let trip {
                        HStack {
                            Button("拍照") {
                                guard UIImagePickerController.isSourceTypeAvailable(.camera) else { exportError = "相機不可用"; return }
                                photoTrip = trip.id; showCamera = true
                            }.disabled(busy)
                            PhotosPicker(selection:$photoItems,maxSelectionCount:10,matching:.images) { Text("匯入照片") }.disabled(busy)
                        }
                        ForEach(markers) { marker in
                            Button { viewPhoto(marker) } label: {
                                Label(Date(timeIntervalSince1970:marker.t).formatted()+" · "+(marker.lat == nil ? "未定位" : marker.method),systemImage:"camera")
                            }
                        }
                    }
                    Button("允許定位") { recorder.requestPermission() }
                    Button("允許背景定位") { recorder.requestAlwaysPermission() }
                    Divider()
                    Text("歷史旅程").font(.headline)
                    ForEach(recorder.trips) { row in
                        HStack {
                            Button {
                                selected = row.id; camera = .automatic
                            } label: {
                                Text(Date(timeIntervalSince1970:row.start).formatted()+" · "+String(format:"%.2f km",row.distance/1000)+" · \(row.points.count) 點")
                            }.disabled(recorder.activeID != nil)
                            Spacer()
                            Button(role:.destructive) { pendingDelete = row.id } label: { Image(systemName:"trash") }.disabled(row.end == nil || busy)
                        }
                    }
                    Button("匯出 GPS 診斷 JSON") {
                        recorder.refresh()
                        guard recorder.readError == nil else { return }
                        do {
                            document = TripExport(data:try JSONEncoder().encode(recorder.trips))
                            exporting = true
                        } catch { exportError = error.localizedDescription }
                    }
                    if let exportError { Text(exportError).foregroundStyle(.red) }
                }.padding()
            }
            .safeAreaInset(edge:.bottom) {
                HStack {
                    Button(recorder.activeID == nil ? "開始記錄" : "恢復記錄") { recorder.startOrResume(); camera = .automatic }
                        .buttonStyle(.borderedProminent).disabled(recorder.status == "Recording")
                    Button("結束並儲存") { recorder.stop() }.buttonStyle(.bordered).disabled(recorder.activeID == nil || busy)
                }.padding().frame(maxWidth:.infinity).background(.regularMaterial)
            }
            .task(id:trip?.id) { reloadMarkers() }
            .onChange(of:photoItems) { _,items in
                guard !items.isEmpty, let id = trip?.id else { return }
                Task { await importPhotos(items,tripID:id) }
            }
            .fullScreenCover(isPresented:$showCamera) {
                NativeCamera { image,time in
                    showCamera = false
                    guard let image, let id = photoTrip else { return }
                    busy = true
                    Task {
                        defer { busy = false; reloadMarkers() }
                        do {
                            let assetID = try await PhotoLibrary.save(image,time:time)
                            // Picker completion is not the shutter timestamp: do not infer a location.
                            try recorder.associatePhoto(tripID:id,assetID:assetID,time:time,location:nil,allowTimeMatch:false)
                        } catch { exportError = error.localizedDescription }
                    }
                }.ignoresSafeArea()
            }
            .sheet(isPresented:$showPreview) {
                if let preview { Image(uiImage:preview).resizable().scaledToFit().padding() }
            }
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
            .onChange(of:phase) { _,new in if new == .active { recorder.refresh() } }
            .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"MemoryWalk-native-diagnostics") { result in
                if case .failure(let error) = result { exportError = error.localizedDescription }
            }
        }
    }
}
