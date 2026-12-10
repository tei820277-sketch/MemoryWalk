import SwiftUI
import MapKit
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
                    Text(recorder.status).font(.headline)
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
                    }.frame(height:300)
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
                    Button("允許定位") { recorder.requestPermission() }
                    Button("允許背景定位") { recorder.requestAlwaysPermission() }
                    Button(recorder.activeID == nil ? "開始記錄" : "恢復記錄") { recorder.startOrResume(); camera = .automatic }
                        .buttonStyle(.borderedProminent)
                    Button("結束並儲存") { recorder.stop() }.disabled(recorder.activeID == nil)
                    Divider()
                    Text("歷史旅程").font(.headline)
                    ForEach(recorder.trips) { row in
                        Button {
                            selected = row.id; camera = .automatic
                        } label: {
                            Text(Date(timeIntervalSince1970:row.start).formatted()+" · \(row.points.count) 點")
                        }.disabled(recorder.activeID != nil)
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
            .onChange(of:phase) { _,new in if new == .active { recorder.refresh() } }
            .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"MemoryWalk-native-diagnostics") { result in
                if case .failure(let error) = result { exportError = error.localizedDescription }
            }
        }
    }
}
