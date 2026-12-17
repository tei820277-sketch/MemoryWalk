import SwiftUI
import Photos
import AVKit

private enum TripMedia {
    private static func screenRecording(_ asset: PHAsset) -> Bool {
        guard asset.mediaType == .video else { return false }
        return PHAssetResource.assetResources(for:asset).contains {
            let name = $0.originalFilename.lowercased()
            return name.hasPrefix("rpreplay") || name.hasPrefix("screenrecording") || name.hasPrefix("screen recording")
        }
    }

    static func candidate(_ asset: PHAsset, trip: RecordedTrip, known: Set<String>) -> MediaMatch? {
        guard let date = asset.creationDate, asset.mediaType == .image || asset.mediaType == .video else { return nil }
        return MediaMatch.evaluate(trip,id:asset.localIdentifier,time:date.timeIntervalSince1970,
            kind:asset.mediaType == .video ? .video : .photo,location:asset.location,
            excluded:asset.mediaSubtypes.contains(.photoScreenshot) || screenRecording(asset),
            known:known)
    }

    static func scan(_ trip: RecordedTrip, known: Set<String>) async -> [MediaMatch] {
        guard let end = trip.end else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format:"creationDate >= %@ AND creationDate <= %@",
            NSDate(timeIntervalSince1970:trip.start),NSDate(timeIntervalSince1970:end))
        options.sortDescriptors = [NSSortDescriptor(key:"creationDate",ascending:true)]
        let assets = PHAsset.fetchAssets(with:options)
        var matches = [MediaMatch]()
        for index in 0..<assets.count {
            if Task.isCancelled { return [] }
            if let match = candidate(assets.object(at:index),trip:trip,known:known) { matches.append(match) }
        }
        return matches
    }
}

struct TripMediaReview: View {
    let trip: RecordedTrip
    let recorder: LocationRecorder
    @Environment(\.dismiss) private var dismiss
    @State private var rows = [MediaMatch]()
    @State private var chosen = Set<String>()
    @State private var notice = "正在比對影像…"
    @State private var excluded = Set<String>()
    @State private var showExcluded = false
    @State private var limited = false

    var includeMedia = true
    @State private var original = JourneyStyle()
    @State private var title = ""
    @State private var cover: String?
    @State private var entries = [JourneyNote]()
    @State private var initial = [JourneyNote]()
    @State private var existing = [String]()
    @State private var summary = ""
    @State private var locations = [Double:String]()
    @State private var ready = false
    @State private var discard = false
    @State private var issue: String?
    @FocusState private var focused: UUID?

    private var dirty: Bool {
        title != original.name || cover != original.cover || entries != initial
    }
    private var coverIDs: [String] {
        existing + rows.filter { chosen.contains($0.id) }.map(\.id)
    }
    private func stamp(_ note: JourneyNote) -> String {
        var result = Date(timeIntervalSince1970:note.created).formatted(date:.numeric,time:.shortened)
        if let time = note.fixTime, let place = locations[time] {
            result += place
        } else if trip.end == nil { result += " · 未附位置" }
        return result
    }
    private var journal: some View {
        Section {
            ForEach($entries) { $entry in
                VStack(alignment:.leading,spacing:6) {
                    Text(stamp(entry)).font(.caption).foregroundStyle(.secondary)
                    TextField("寫下這趟旅程的感受…",text:$entry.text,axis:.vertical)
                        .lineLimit(3...10).focused($focused,equals:entry.id)
                        .accessibilityLabel("旅程心得")
                }.padding(.vertical,4)
            }.onDelete { entries.remove(atOffsets:$0) }
        } header: {
            Text("旅程心得")
        } footer: {
            Text("點文字欄即可打字，或按鍵盤麥克風聽寫。只保存文字。左滑可移除一則心得。")
        }
    }
    private var covers: some View {
        Section("旅程封面") {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    Button { cover = nil } label: {
                        Text("自動").frame(width:68,height:68)
                            .background(.thinMaterial,in:RoundedRectangle(cornerRadius:10))
                            .overlay { if cover == nil { RoundedRectangle(cornerRadius:10).stroke(.green,lineWidth:2) } }
                    }
                    LazyHStack {
                        ForEach(coverIDs,id:\.self) { asset in
                            Button { cover = asset } label: {
                                MarkerThumbnail(assetID:asset).overlay(alignment:.topTrailing) {
                                    if cover == asset {
                                        Image(systemName:"checkmark.circle.fill").foregroundStyle(.white,.green)
                                    }
                                }
                            }.accessibilityLabel("選為旅程封面")
                        }
                    }
                }.buttonStyle(.plain).padding(3)
            }
        }
    }

    private func availableCovers(_ markers: [PhotoMarker]) -> [String] {
        let ids = markers.filter { $0.kind != .pin }.map(\.assetID)
        let allowed = AtlasLoader.accessible(ids)
        return ids.filter { allowed.contains($0) }
    }
    private func prepare() {
        guard !ready else { return }
        original = JourneyStyle.read(trip.id)
        title = original.name
        cover = original.cover
        let live = recorder.activeID == trip.id && recorder.status == "Recording"
        let draft = JourneyNote.draft(for:trip,recording:live,now:Date().timeIntervalSince1970)
        entries = [draft] + (original.notes ?? [])
        initial = entries
        let times = Set(entries.compactMap(\.fixTime))
        if !times.isEmpty {
            var positions = [Double:String]()
            for p in trip.points where times.contains(p.t) {
                positions[p.t] = String(format:" · %.5f, %.5f",p.lat,p.lon)
            }
            locations = positions
        }
        let elapsed = Int(max(0,(trip.end ?? draft.created) - trip.start))
        summary = Date(timeIntervalSince1970:trip.start).formatted(date:.numeric,time:.shortened)
            + String(format:" · %.2f km · %d:%02d:%02d",trip.distance/1000,elapsed/3600,elapsed/60%60,elapsed%60)
        ready = true
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(summary)
                        .font(.subheadline).foregroundStyle(.secondary)
                    TextField("旅程名稱（留空沿用日期與時間）",text:$title)
                }
                journal
                if !coverIDs.isEmpty { covers }
                if includeMedia && !notice.isEmpty {
                    Section("旅程影像") {
                        Text(notice).font(.subheadline).foregroundStyle(.secondary)
                        if limited { Text("僅比對已授權的影像").foregroundStyle(.secondary) }
                        if rows.contains(where: { excluded.contains($0.id) }) {
                            Toggle("顯示已移除項目，可手動加回",isOn:$showExcluded)
                                .onChange(of:showExcluded) { _, show in if !show { chosen.subtract(excluded) } }
                        }
                        ForEach(rows.filter { showExcluded || !excluded.contains($0.id) }) { row in
                            Button {
                                if !chosen.insert(row.id).inserted { chosen.remove(row.id) }
                            } label: {
                                HStack {
                                    MarkerThumbnail(assetID:row.id)
                                    VStack(alignment:.leading) {
                                        Text(row.marker.kind == .video ? "影片" : "照片")
                                        Text(Date(timeIntervalSince1970:row.marker.t),style:.time)
                                        Text(excluded.contains(row.id) ? "已移除，勾選即可加回" : row.reason).font(.caption)
                                    }
                                    Spacer()
                                    Image(systemName:chosen.contains(row.id) ? "checkmark.circle.fill" : "circle")
                                }
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("旅程回憶")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(dirty)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(dirty ? "取消" : "稍後") {
                        if dirty { discard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button(chosen.isEmpty ? "儲存" : "儲存並加入 \(chosen.count) 項") { save() }
                        .disabled(!ready)
                }
                ToolbarItemGroup(placement:.keyboard) {
                    Spacer()
                    Button("完成") { focused = nil }
                }
            }
            .confirmationDialog("放棄未儲存的變更？",isPresented:$discard,titleVisibility:.visible) {
                Button("放棄變更",role:.destructive) { dismiss() }
                Button("繼續編輯",role:.cancel) {}
            }
            .alert("旅程回憶",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
                Button("好") { issue = nil }
            } message: { Text(issue ?? "") }
            .onChange(of:chosen) { _, ids in
                if let cover, rows.contains(where:{ $0.id == cover }), !ids.contains(cover) {
                    self.cover = nil
                }
            }
            .onAppear { prepare() }
            .task {
                if !includeMedia {
                    if trip.end != nil {
                        let assets = (try? recorder.photos(trip.id)) ?? []
                        existing = availableCovers(assets)
                    }
                    return
                }
                let status = await PHPhotoLibrary.requestAuthorization(for:.readWrite)
                guard status == .authorized || status == .limited else {
                    notice = "旅程已儲存。請在設定允許取用照片後再比對。"; return
                }
                limited = status == .limited
                do {
                    let assets = try recorder.photos(trip.id)
                    let known = Set(assets.map(\.assetID))
                    existing = availableCovers(assets)
                    excluded = try recorder.exclusions(trip.id)
                    let result = await TripMedia.scan(trip,known:known)
                    guard !Task.isCancelled else { return }
                    rows = result
                    chosen = Set(result.filter(\.suggested).map(\.id)).subtracting(excluded)
                    notice = result.isEmpty ? "" : result.allSatisfy { excluded.contains($0.id) } ? "可重新選取移除的影像。" : "旅程已儲存。請確認要加入的照片與影片。"
                } catch { notice = "旅程影像讀取失敗，請稍後再比對。" }
            }
        }
    }

    private func save() {
        guard recorder.trips.contains(where:{ $0.id == trip.id }) else {
            issue = "找不到原旅程，未寫入變更。"; return
        }
        var style = JourneyStyle.read(trip.id)
        guard style.notes == original.notes, style.name == original.name else {
            issue = "旅程已在其他畫面變更，請先複製心得再重新開啟。"; return
        }
        style.name = title.trimmingCharacters(in:.whitespacesAndNewlines)
        let previousIDs = Set((original.notes ?? []).map(\.id))
        if entries.contains(where:{ previousIDs.contains($0.id) && $0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }) {
            issue = "原有心得不可留白，若要移除請左滑該則心得。"; return
        }
        let saved = entries.compactMap { item -> JourneyNote? in
            var note = item
            note.text = note.text.trimmingCharacters(in:.whitespacesAndNewlines)
            return note.text.isEmpty ? nil : note
        }
        style.notes = saved.isEmpty ? nil : saved
        guard style.validNotes, style.name.utf8.count <= 4096, !style.name.utf8.contains(0) else {
            issue = "名稱或心得過長，或包含無效字元。請縮短後再儲存。"; return
        }
        // Keep the journal independent of photo authorization and import failures.
        do { try style.save(trip.id) }
        catch { issue = "心得未能儲存，請再試一次。"; return }
        original = style
        initial = entries
        title = style.name
        var failed = Set<String>()
        for row in rows where chosen.contains(row.id) {
            guard let asset = PhotoLibrary.asset(row.id),
                  let now = TripMedia.candidate(asset,trip:trip,known:[]),
                  now.marker.kind == row.marker.kind, now.marker.t == row.marker.t,
                  now.marker.lat == row.marker.lat, now.marker.lon == row.marker.lon,
                  now.marker.method == row.marker.method else { failed.insert(row.id); continue }
            do { try recorder.addReviewedMedia(row.marker) }
            catch { failed.insert(row.id) }
        }
        if cover != original.cover {
            if let id = cover, failed.contains(id) || PhotoLibrary.asset(id) == nil {
                cover = nil
                issue = "心得已儲存，封面影像無法取用，請重新選擇。"
            } else {
                style.cover = cover
                do { try style.save(trip.id); original = style }
                catch { issue = "心得已儲存，封面未能儲存。" }
            }
        }
        if failed.isEmpty && issue == nil { dismiss(); return }
        existing += rows.filter { chosen.contains($0.id) && !failed.contains($0.id) }.map(\.id)
        rows.removeAll { chosen.contains($0.id) && !failed.contains($0.id) }
        chosen = []
        if !failed.isEmpty { issue = "心得已儲存，\(failed.count) 項影像無法加入，請稍後重新比對。" }
    }
}

struct TripVideo: View {
    let marker: PhotoMarker
    @State private var player: AVPlayer?
    @State private var unavailable = false
    @State private var request: PHImageRequestID?
    var body: some View {
        Group {
            if let player { VideoPlayer(player:player) }
            else if unavailable { Text("影片暫時無法播放，請檢查網路與相簿權限。") }
            else { ProgressView("載入影片…") }
        }
        .onAppear {
            guard let asset = PhotoLibrary.asset(marker.assetID) else { unavailable = true; return }
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            request = PHImageManager.default().requestPlayerItem(forVideo:asset,options:options) { item,_ in
                DispatchQueue.main.async {
                    guard request != nil else { return }
                    if let item { player = AVPlayer(playerItem:item) } else { unavailable = true }
                }
            }
        }
        .onDisappear {
            player?.pause()
            if let request { PHImageManager.default().cancelImageRequest(request) }
            request = nil
        }
    }
}
