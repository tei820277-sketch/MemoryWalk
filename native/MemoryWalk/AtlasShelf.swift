import SwiftUI
import MapKit
import Photos

enum AtlasLoader {
    static func accessible(_ ids:[String]) -> Set<String> {
        let status = PHPhotoLibrary.authorizationStatus(for:.readWrite)
        guard !ids.isEmpty, status == .authorized || status == .limited else { return [] }
        var available = Set<String>()
        let assets = PHAsset.fetchAssets(withLocalIdentifiers:ids,options:nil)
        for i in 0..<assets.count { available.insert(assets.object(at:i).localIdentifier) }
        return available
    }
    static func prepare(_ visits: [AtlasVisit]) async -> [AtlasSpot] {
        let available = accessible(Array(Set(visits.compactMap { $0.asset })))
        // Keep endpoints for city membership even if the journey also has media.
        return AtlasSpot.group(visits.filter { $0.startOnly || ($0.asset.map(available.contains) ?? true) })
    }
}

struct UnassignedJourney: Identifiable {
    let id:String
    let name:String
    let start:Double
    var title:String {
        let date = Date(timeIntervalSince1970:start).formatted()
        return name.isEmpty ? date : name + " · " + date
    }
}

struct AtlasShelf: View {
    let spots: [AtlasSpot]
    let pendingTrips: [UnassignedJourney]
    let openTrip: (String) -> Void
    let isCity: Bool
    let edit: (AtlasSpot) -> Void
    let choose: (AtlasSpot) -> Void
    @Binding var page: Int
    @State private var browse = false
    @State private var search = ""
    @State private var pendingOnly = false
    private var results: [AtlasSpot] {
        spots.filter { spot in
            (search.isEmpty || ([spot.title]+spot.address+spot.path).joined(separator:" ").localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        let pages = AtlasSpot.pages(spots)
        VStack(spacing:3) {
            HStack {
                Text(isCity ? "我的旅程" : "去過的地方").font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength:4)
                if pages.count > 1 {
                    Text("\(min(page+1,pages.count))/\(pages.count)").font(.caption)
                }
                Button("查看全部") { pendingOnly = false; search = ""; browse = true }.font(.caption.bold())
            }
            let pending = pendingTrips.count
            if pending > 0 {
                Button("待辨識旅程（\(pending)）") { pendingOnly = true; search = ""; browse = true }.font(.caption)
            }
            if isCity && !spots.isEmpty {
                Text("點選查看完整路線 · 長按編輯名稱與封面").font(.caption2).foregroundStyle(.secondary)
            }
            if spots.isEmpty {
                Text("此範圍尚無已定位的旅程").font(.caption).padding(.vertical,6)
            } else {
                TabView(selection:$page) {
                    ForEach(pages.indices,id:\.self) { i in
                        HStack(spacing:6) {
                            ForEach(pages[i]) { item in
                                Button { choose(item) } label: {
                                    VStack(spacing:1) {
                                        AtlasCover(spot:item)
                                        Text(item.title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.72)
                                        Text(item.subtitle).font(.caption2).lineLimit(1).minimumScaleFactor(0.65)
                                    }.frame(maxWidth:.infinity)
                                }
                                .contextMenu {
                                    if item.tripID != nil {
                                        Button("編輯名稱與封面") { edit(item) }
                                    }
                                }
                            }
                            ForEach(0..<(3-pages[i].count),id:\.self) { _ in
                                Color.clear.frame(maxWidth:.infinity)
                            }
                        }.tag(i)
                    }
                }.tabViewStyle(.page(indexDisplayMode:.never)).frame(height:112)
                    .onChange(of:pages.count) { _,count in page = min(page,max(0,count-1)) }
            }
        }.padding(.horizontal)
        .sheet(isPresented:$browse) {
            NavigationStack {
                List {
                    if pendingOnly {
                        ForEach(pendingTrips.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { trip in
                            Button(trip.title) { browse = false; openTrip(trip.id) }
                        }
                    } else {
                        ForEach(results) { spot in
                            Button {
                                browse = false
                                choose(spot)
                            } label: {
                                HStack {
                                    AtlasCover(spot:spot)
                                    VStack(alignment:.leading) {
                                        Text(spot.title)
                                        Text((spot.address.isEmpty ? spot.path : spot.address).joined(separator:" · ")).font(.caption)
                                        Text(spot.subtitle).font(.caption)
                                    }
                                }
                            }
                        }
                    }
                }.searchable(text:$search,prompt:pendingOnly ? "搜尋旅程名稱或日期" : "搜尋地名或旅程")
                    .navigationTitle(pendingOnly ? "待辨識旅程" : (isCity ? "所有旅程" : "所有地點"))
                    .toolbar { Button("完成") { browse = false } }
            }
        }
    }
}

struct AtlasCover: View {
    let spot: AtlasSpot
    var body: some View {
        if let id = spot.cover {
            MarkerThumbnail(assetID:id).id(id)
        } else {
            Image(systemName:spot.first.startOnly ? "flag.fill" : "mappin.and.ellipse")
                .frame(width:72,height:72).background(.green.opacity(0.1),in:RoundedRectangle(cornerRadius:8))
        }
    }
}

struct JourneyEditor: View {
    let card: AtlasSpot
    let saved: (JourneyStyle) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var style = JourneyStyle()
    @State private var error = false
    private var assets: [String] {
        var ids = Set<String>()
        return card.items.compactMap { $0.asset }.filter { ids.insert($0).inserted }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("旅程名稱") {
                    TextField("留空使用日期與時間",text:$style.name)
                }
                Section("旅程封面") {
                    Button("自動選擇") { style.cover = nil }
                    if assets.isEmpty { Text("這趟旅程沒有可使用的照片或影片") }
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:76))]) {
                        ForEach(assets,id:\.self) { asset in
                            Button { style.cover = asset } label: {
                                MarkerThumbnail(assetID:asset).overlay(alignment:.topTrailing) {
                                    if style.cover == asset {
                                        Image(systemName:"checkmark.circle.fill").foregroundStyle(.white,.green)
                                    }
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if error { Text("未能儲存，請再試一次。") }
            }
            .navigationTitle("編輯旅程")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("儲存") {
                        guard let id = card.tripID else { return }
                        style.name = style.name.trimmingCharacters(in:.whitespacesAndNewlines)
                        do {
                            guard style.name.utf8.count <= 4096, !style.name.utf8.contains(0) else { self.error = true; return }
                            try style.save(id)
                            saved(style)
                            dismiss()
                        } catch { self.error = true }
                    }
                }
            }
            .onAppear {
                if let id = card.tripID { style = JourneyStyle.read(id) }
            }
        }
    }
}
