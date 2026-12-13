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
        return AtlasSpot.group(MediaVisibility.eligible(visits,available:available))
    }
}

struct AtlasShelf: View {
    let spots: [AtlasSpot]
    let all: [AtlasSpot]
    let choose: (AtlasSpot) -> Void
    @Binding var page: Int
    @State private var browse = false
    @State private var search = ""
    @State private var pendingOnly = false
    private var results: [AtlasSpot] {
        all.filter { spot in
            (!pendingOnly || spot.path.isEmpty) &&
            (search.isEmpty || ([spot.title]+spot.address+spot.path).joined(separator:" ").localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        let pages = AtlasSpot.pages(spots)
        VStack(spacing:3) {
            HStack {
                Text("去過的地方").font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength:4)
                if pages.count > 1 {
                    Text("\(min(page+1,pages.count))/\(pages.count)").font(.caption)
                }
                Button("查看全部") { pendingOnly = false; search = ""; browse = true }.font(.caption.bold())
            }
            let pending = all.filter { $0.path.isEmpty }.count
            if pending > 0 {
                Button("待辨識地點（\(pending)）") { pendingOnly = true; search = ""; browse = true }.font(.caption)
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
                                        Text("\(item.visits.count) 趟旅程").font(.caption2)
                                    }.frame(maxWidth:.infinity)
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
                List(results) { spot in
                    Button {
                        browse = false
                        choose(spot)
                    } label: {
                        HStack {
                            AtlasCover(spot:spot)
                            VStack(alignment:.leading) {
                                Text(spot.title)
                                Text((spot.address.isEmpty ? spot.path : spot.address).joined(separator:" · ")).font(.caption)
                                Text("\(spot.visits.count) 趟旅程").font(.caption)
                            }
                        }
                    }
                }.searchable(text:$search,prompt:"搜尋地名或行政區")
                    .navigationTitle(pendingOnly ? "待辨識地點" : "所有地點")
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

struct AtlasHistory: View {
    let spot: AtlasSpot
    let open: (String) -> Void
    var body: some View {
        NavigationStack {
            List(spot.visits,id:\.trip) { v in
                Button { open(v.trip) } label: {
                    HStack {
                        Text(Date(timeIntervalSince1970:v.date).formatted())
                        Spacer()
                        Image(systemName:"chevron.right")
                    }
                }
            }.navigationTitle(spot.title).navigationBarTitleDisplayMode(.inline)
        }.presentationDetents([.medium,.large])
    }
}
