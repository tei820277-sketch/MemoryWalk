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
    @ObservedObject var recorder: LocationRecorder
    @Environment(\.dismiss) private var dismiss
    @State private var rows = [MediaMatch]()
    @State private var chosen = Set<String>()
    @State private var notice = "正在比對影像…"
    @State private var excluded = Set<String>()
    @State private var showExcluded = false
    @State private var limited = false

    var body: some View {
        NavigationStack {
            List {
                Text(notice)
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
            .navigationTitle("旅程影像")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("稍後") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("加入 \(chosen.count) 項") { save() }.disabled(chosen.isEmpty)
                }
            }
            .task {
                let status = await PHPhotoLibrary.requestAuthorization(for:.readWrite)
                guard status == .authorized || status == .limited else {
                    notice = "旅程已儲存。請在設定允許取用照片後再比對。"; return
                }
                limited = status == .limited
                do {
                    let known = Set(try recorder.photos(trip.id).map(\.assetID))
                    excluded = try recorder.exclusions(trip.id)
                    let result = await TripMedia.scan(trip,known:known)
                    guard !Task.isCancelled else { return }
                    rows = result
                    chosen = Set(result.filter(\.suggested).map(\.id)).subtracting(excluded)
                    notice = result.allSatisfy { excluded.contains($0.id) } ? "旅程已儲存，沒有新的可用影像。" : "旅程已儲存。請確認要加入的照片與影片。"
                } catch { notice = "旅程影像讀取失敗，請稍後再比對。" }
            }
        }
    }

    private func save() {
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
        if failed.isEmpty { dismiss(); return }
        rows.removeAll { chosen.contains($0.id) && !failed.contains($0.id) }
        chosen = []
        notice = "\(failed.count) 項已變更、無法讀取或寫入，請稍後重新比對。"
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
