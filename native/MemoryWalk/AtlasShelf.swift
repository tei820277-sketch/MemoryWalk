import SwiftUI
import MapKit
import Photos

enum AtlasLoader {
    static func prepare(_ visits: [AtlasVisit]) async -> [AtlasSpot] {
        let ids = Array(Set(visits.compactMap { $0.asset }))
        var available = Set<String>()
        if !ids.isEmpty {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers:ids,options:nil)
            for i in 0..<assets.count { available.insert(assets.object(at:i).localIdentifier) }
        }
        return AtlasSpot.group(visits.map { v in
            AtlasVisit(trip:v.trip,date:v.date,lat:v.lat,lon:v.lon,
                       asset:v.asset.flatMap { available.contains($0) ? $0 : nil },startOnly:v.startOnly)
        })
    }
}

struct AtlasShelf: View {
    let spots: [AtlasSpot]
    let all: [AtlasSpot]
    let choose: (AtlasSpot) -> Void
    @State private var page = 0
    @State private var browse = false
    @State private var search = ""
    private var results: [AtlasSpot] {
        all.filter { search.isEmpty || ([$0.title]+$0.path).joined(separator:" ").localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        let pages = AtlasSpot.pages(spots)
        VStack(spacing:3) {
            HStack {
                Text("去過的地方").font(.headline)
                Spacer()
                if pages.count > 1 {
                    if pages.count <= 7 {
                        ForEach(pages.indices,id:\.self) { i in
                            Circle().fill(Color.green.opacity(page == i ? 1 : 0.22)).frame(width:7,height:7)
                        }
                    }
                    Text("\(min(page+1,pages.count))/\(pages.count)").font(.caption)
                }
                Button("查看全部") { search = ""; browse = true }.font(.caption.bold())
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
                                        Text(item.title).font(.caption.bold()).lineLimit(1)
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
                    .onChange(of:spots.map(\.id)) { _,_ in page = 0 }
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
                                Text(spot.path.joined(separator:" · ")).font(.caption)
                                Text("\(spot.visits.count) 趟旅程").font(.caption)
                            }
                        }
                    }
                }.searchable(text:$search,prompt:"搜尋地名或行政區")
                    .navigationTitle("所有地點")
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
