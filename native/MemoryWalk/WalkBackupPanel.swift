import SwiftUI
import PhotosUI
import Photos
import UniformTypeIdentifiers

struct WalkBackupPanel: View {
    @ObservedObject var recorder: LocationRecorder
    let onRestore: () -> Void
    @State private var file: TripExport?
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: WalkArchive?
    @State private var confirm = false
    @State private var working = false
    @State private var message = ""

    private static func load(_ url:URL) async throws -> WalkArchive {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        return try WalkArchive.decode(input.read(upToCount:WalkArchive.limit+1) ?? Data())
    }
    var body: some View {
        GroupBox("旅程備份與還原") {
            VStack(alignment:.leading,spacing:8) {
                Text("包含旅程名稱、封面索引、軌跡、地標、影像索引與排除紀錄。原始照片與影片請另行備份。檔案未加密，請存至私人位置。").font(.caption)
                HStack {
                    Button("匯出備份") {
                        working = true
                        Task {
                            defer { working = false }
                            do {
                                let snapshot = try recorder.snapshot()
                                let bytes = try await Task.detached { try snapshot.encoded() }.value
                                file = TripExport(data:bytes)
                                exporting = true
                            } catch { message = error.localizedDescription }
                        }
                    }
                    Button("選擇備份還原") { importing = true }
                }.buttonStyle(.bordered).disabled(working || recorder.activeID != nil)
                if working { ProgressView() }
                if recorder.activeID != nil { Text("請先結束旅程。").font(.caption) }
                if !message.isEmpty { Text(message).font(.caption) }
            }
        }
        .fileExporter(isPresented:$exporting,document:file,contentType:.json,defaultFilename:"MemoryWalk-Backup-v1") { result in
            file = nil
            switch result {
            case .success: message = "旅程備份已匯出。"
            case .failure(let error): message = error.localizedDescription
            }
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]) { result in
            working = true
            Task {
                defer { working = false }
                do {
                    let url = try result.get()
                    pending = try await Self.load(url)
                    confirm = true
                } catch { message = error.localizedDescription }
            }
        }
        .alert("還原旅程？",isPresented:$confirm) {
            Button("只新增缺少的旅程") {
                guard let archive = pending else { return }
                defer { pending = nil }
                do {
                    let n = try recorder.restore(archive)
                    message = "新增 \(n) 趟，略過同編號 \(archive.entries.count-n) 趟。請至照片頁確認影像連結。"
                    onRestore()
                } catch { message = "還原失敗，未新增旅程。\(error.localizedDescription)" }
            }
            Button("取消",role:.cancel) { pending = nil }
        } message: {
            Text("共 \(pending?.entries.count ?? 0) 趟。只使用可信任的備份。相同編號一律保留手機版本。")
        }
    }
}

struct MediaRelink: View {
    let marker: PhotoMarker
    let commit: (String) throws -> Void
    @State private var selection: PhotosPickerItem?
    @State private var candidate: String?
    @State private var date = ""
    @State private var warning = ""
    var body: some View {
        PhotosPicker(selection:$selection,matching:marker.kind == .video ? .videos : .images) {
            Image(systemName:"link").accessibilityLabel("重新連結原始影像")
        }
        .onChange(of:selection) { _, item in
            guard let item else { return }
            selection = nil
            guard let id = item.itemIdentifier, let asset = PhotoLibrary.asset(id),
                  asset.mediaType == (marker.kind == .video ? .video : .image) else {
                warning = "無法存取此影像，請檢查圖庫權限。"; return
            }
            date = asset.creationDate?.formatted() ?? "未知時間"
            candidate = id
        }
        .alert("確認重新連結？",isPresented:Binding(get:{ candidate != nil },set:{ if !$0 { candidate = nil } })) {
            Button("確認替換") {
                guard let id = candidate else { return }
                do { try commit(id) } catch { warning = "無法連結，請確認影像未重複、未排除且標記仍存在。" }
            }
            Button("取消",role:.cancel) {}
        } message: {
            Text("原標記：\(Date(timeIntervalSince1970:marker.t).formatted())\n選取影像：\(date)\n只替換連結，保留原時間及位置。")
        }
        .alert("重新連結",isPresented:Binding(get:{ !warning.isEmpty },set:{ if !$0 { warning = "" } })) {
            Button("好") { warning = "" }
        } message: { Text(warning) }
    }
}
