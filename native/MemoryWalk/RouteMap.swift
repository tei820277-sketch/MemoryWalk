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

struct RouteMap: View {
    @Binding var camera: MapCameraPosition
    let trip: RecordedTrip?
    let markers: [PhotoMarker]
    let open: (PhotoMarker) -> Void
    @State private var spacing = 0.0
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
            Map(position:$camera) {
                if let trip {
                    ForEach(Array(segments(trip.points).enumerated()),id:\.offset) { item in
                        if item.element.count > 1 { MapPolyline(coordinates:item.element).stroke(.blue,lineWidth:5) }
                    }
                    if let p = trip.points.last {
                        Marker("最後定位",coordinate:CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon))
                    }
                }
                ForEach(RouteGroup.groups(markers,spacing:spacing)) { group in
                    Annotation("",coordinate:group.position.coordinate) {
                        RouteBadge(group:group,open:open)
                    }.annotationTitles(.hidden)
                }
            }
            .onMapCameraChange(frequency:.onEnd) { context in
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
