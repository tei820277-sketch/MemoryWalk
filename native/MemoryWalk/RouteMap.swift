import SwiftUI
import MapKit
import MetricKit

final class HangSummary: NSObject, MXMetricManagerSubscriber {
    static let shared = HangSummary()
    private override init() {
        super.init()
        MXMetricManager.shared.add(self)
    }
    func didReceive(_ payloads: [MXMetricPayload]) {}
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for hang in payload.hangDiagnostics ?? [] {
                let duration = hang.hangDuration.converted(to:.seconds).value
                let received = Date().formatted(date:.numeric,time:.shortened)
                let message = "收到停頓報告 " + received + String(format:" · %.1f 秒",duration)
                UserDefaults.standard.set(message,forKey:"mw.lastHangSummary")
            }
        }
    }
}

struct HangSummaryLabel: View {
    @AppStorage("mw.lastHangSummary") private var summary = "尚未收到系統停頓報告"
    var body: some View { Text(summary).font(.caption) }
}

// Display-only course inferred from accepted fixes. Never bridge a recording gap.
struct RouteCourse {
    private(set) var degrees: Double?
    private var anchor: RecordedFix?
    private(set) var lastTime: Double?
    private(set) var position: RecordedFix?

    mutating func accept(_ fix: RecordedFix) {
        guard lastTime.map({ fix.t > $0 }) ?? true else { return }
        if fix.gap || fix.t - (lastTime ?? fix.t) > 15 { anchor = nil }
        lastTime = fix.t
        guard (0...25).contains(fix.accuracy) else {
            anchor = nil
            return
        }
        let prior = position
        position = fix
        guard let start = anchor, fix.t - start.t <= 20 else {
            anchor = fix
            return
        }
        let rad = Double.pi / 180
        let delta = (fix.lon - start.lon) * rad
        let east = atan2(sin(delta), cos(delta)) * cos((fix.lat + start.lat) * rad / 2)
        let north = (fix.lat - start.lat) * rad
        let meters = hypot(east, north) * 6_371_000
        let speed = meters / (fix.t - start.t)
        guard speed <= 90 else { position = prior; anchor = nil; return }
        guard meters >= max(6, max(start.accuracy, fix.accuracy) * 1.3),
              speed >= 0.55 else { return }
        anchor = fix
        let bearing = atan2(east, north) / rad
        // Unwrap across north so a 359° to 1° turn takes the short path.
        let previous = degrees ?? bearing
        let turn = (bearing - previous) * rad
        let change = atan2(sin(turn), cos(turn)) / rad
        if degrees == nil || abs(change) >= 8 { degrees = previous + change }
    }

    func camera(northUp: Bool) -> MapCameraPosition? {
        guard let p = position else { return nil }
        let heading = northUp ? 0 : (degrees ?? 0)
        let radians = heading * .pi / 180
        let center = MKMapPoint(CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon))
        let lead = northUp || degrees == nil ? 0 : 80 * MKMapPointsPerMeterAtLatitude(p.lat)
        let ahead = MKMapPoint(x:center.x + sin(radians) * lead,
                               y:center.y - cos(radians) * lead)
        return .camera(MapCamera(centerCoordinate:ahead.coordinate,distance:700,
                                 heading:heading,pitch:0))
    }
}

struct RouteMap: View {
    @Binding var camera: MapCameraPosition
    @Binding var follow: Bool
    @Binding var northUp: Bool
    let live: Bool
    let navigation: RouteCourse
    let trip: RecordedTrip?
    let markers: [PhotoMarker]
    let open: (PhotoMarker) -> Void
    @State private var spacing = 0.0
    @State private var mapHeading = 0.0
    private func segments(_ points: [RecordedFix]) -> [[CLLocationCoordinate2D]] {
        var result: [[CLLocationCoordinate2D]] = []
        for p in points {
            if result.isEmpty || p.gap { result.append([]) }
            result[result.count-1].append(CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon))
        }
        return result
    }
    var body: some View {
        GeometryReader { geometry in
            Map(position:$camera,interactionModes:[.pan,.zoom]) {
                if let trip {
                    ForEach(Array(segments(trip.points).enumerated()),id:\.offset) { item in
                        if item.element.count > 1 { MapPolyline(coordinates:item.element).stroke(.blue,lineWidth:5) }
                    }
                    if live, let p = navigation.position ?? trip.points.last {
                        Annotation("",coordinate:CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon)) {
                            Image(systemName: navigation.degrees == nil ? "circle.fill" : "location.north.fill")
                                .font(.title2.bold()).foregroundStyle(.blue)
                                .rotationEffect(.degrees((navigation.degrees ?? 0) - mapHeading))
                                .padding(6).background(.white,in:Circle()).shadow(radius:2)
                                .accessibilityLabel("最後定位")
                        }.annotationTitles(.hidden)
                    } else if let p = trip.points.last {
                        Marker("最後定位",coordinate:CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon))
                    }
                }
                ForEach(RouteGroup.groups(markers,spacing:spacing)) { group in
                    Annotation("",coordinate:group.position.coordinate) {
                        RouteBadge(group:group,open:open)
                    }.annotationTitles(.hidden)
                }
            }
            .mapControls { }
            .onChange(of:camera.positionedByUser) { _, manual in
                if manual && live { follow = false }
            }
            .overlay(alignment:.topTrailing) {
                if live {
                    Button {
                        if follow { northUp.toggle() }
                        follow = true
                    } label: {
                        Group {
                            if follow {
                                VStack(spacing:0) {
                                    Text("N").font(.caption.bold())
                                    Image(systemName:"arrow.up").font(.headline)
                                }
                            } else {
                                Image(systemName:"location.fill")
                            }
                        }
                            .font(.title2).foregroundStyle(.blue)
                            .rotationEffect(.degrees(follow ? -mapHeading : 0))
                            .frame(width:44,height:44).background(.regularMaterial,in:Circle())
                    }
                    .accessibilityLabel(!follow ? "重新跟隨" : (northUp ? "切換為行進方向朝上" : "切換為北方朝上"))
                    .padding(10)
                }
            }
            .onMapCameraChange(frequency:.continuous) { context in
                if live && abs(mapHeading - context.camera.heading) >= 0.5 {
                    mapHeading = context.camera.heading
                }
            }
            .onMapCameraChange(frequency:.onEnd) { context in
                if mapHeading != context.camera.heading { mapHeading = context.camera.heading }
                let next = context.rect.width * 54 / max(1,Double(geometry.size.width))
                if next.isFinite && abs(next-spacing) > spacing*0.02 { spacing = next }
            }
        }
    }
}

private struct RouteBadge: View {
    let group: RouteGroup
    let open: (PhotoMarker) -> Void
    private func icon(_ m:PhotoMarker) -> String {
        m.kind == .pin ? "mappin" : (m.kind == .video ? "play.circle.fill" : "camera.fill")
    }
    var body: some View {
        if group.items.count > 1 {
            Menu {
                ForEach(Array(group.items.enumerated()),id:\.element.id) { index, m in
                    Button { open(m) } label: {
                        Label("\(index+1) · " + Date(timeIntervalSince1970:m.t).formatted(date:.omitted,time:.standard),systemImage:icon(m))
                    }
                }
            } label: {
                Label(String(group.items.count),systemImage:"square.stack.fill")
                    .font(.caption.bold()).padding(6).background(.yellow,in:Capsule())
            }.accessibilityLabel("查看 \(group.items.count) 個標記")
        } else if let item = group.items.first {
            Button { open(item) } label: {
                Image(systemName:icon(item)).padding(8).background(.yellow,in:Circle())
            }
        }
    }
}
