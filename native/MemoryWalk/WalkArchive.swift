import Foundation
import CoreLocation
import CryptoKit

struct JourneyNote: Codable, Identifiable, Equatable {
    var id = UUID()
    let created: Double
    // Reference the recorded fix, without keeping another copy of its coordinates.
    let fixTime: Double?
    var text = ""

    static func draft(for trip: RecordedTrip, recording: Bool, now: Double) -> Self {
        var time: Double?
        if recording, trip.end == nil, let p = trip.points.last,
           (0...15).contains(now - p.t), (0...50).contains(p.accuracy) {
            time = p.t
        }
        return Self(created:now,fixTime:time)
    }
}

struct JourneyStyle: Codable, Equatable {
    var notes: [JourneyNote]? = nil
    var hasNotes: Bool { !(notes ?? []).isEmpty }
    var validNotes: Bool {
        guard let notes else { return true }
        var ids = Set<UUID>()
        var bytes = 0
        for n in notes {
            bytes += n.text.utf8.count
            guard ids.insert(n.id).inserted, bytes <= 131072,
                  !n.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  !n.text.utf8.contains(0), n.created.isFinite,
                  (0..<253402300800).contains(n.created) else { return false }
            if let t = n.fixTime, !(0...15).contains(n.created - t) { return false }
        }
        return true
    }
    var name = ""
    var cover: String?
    static func key(_ id:String) -> String { "MWJourneyStyle.v1." + id }
    static func read(_ id:String) -> JourneyStyle {
        guard let data = UserDefaults.standard.data(forKey:key(id)),
              let value = try? JSONDecoder().decode(Self.self,from:data) else { return Self() }
        return value
    }
    func save(_ id:String) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(self),forKey:Self.key(id))
    }
}

struct WalkArchive: Codable {
    struct Entry: Codable {
        let trip: RecordedTrip
        let markers: [PhotoMarker]
        let excluded: Set<String>
        // Optional extension: existing v1 backups do not contain this key.
        var style: JourneyStyle? = nil
    }
    struct Envelope: Codable {
        let payload: Data
        let checksum: Data
    }
    enum Failure: LocalizedError {
        case damaged, conflict, active, size
        var errorDescription: String? {
            switch self {
            case .damaged: return "備份格式、版本或內容檢查失敗。"
            case .conflict: return "資料衝突，未覆寫任何旅程。"
            case .active: return "請先結束進行中的旅程。"
            case .size: return "備份超過本版 64 MiB 限制。"
            }
        }
    }
    static let limit = 64 * 1024 * 1024
    let version: Int
    let entries: [Entry]

    func validate() throws {
        let invalid = Failure.damaged
        func valid(_ s:String) -> Bool { !s.isEmpty && !s.utf8.contains(0) }
        func position(_ lat:Double,_ lon:Double) -> Bool {
            CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude:lat,longitude:lon))
        }
        var ids = Set<String>(), keys = Set<String>()
        guard version == 1 else { throw invalid }
        for entry in entries {
            let t = entry.trip
            guard valid(t.id), ids.insert(t.id).inserted, let end = t.end, end >= t.start,
                  t.start >= 0, end < 253402300800 else { throw invalid }
            var last = -Double.infinity
            for p in t.points {
                guard position(p.lat,p.lon), p.accuracy >= 0, p.t > last, p.t >= t.start,
                      p.t < 253402300800 else { throw invalid }
                last = p.t
            }
            var assets = Set<String>()
            for m in entry.markers {
                guard m.trip == t.id, valid(m.id), valid(m.method), valid(m.assetID),
                      keys.insert(m.id).inserted, assets.insert(m.assetID).inserted,
                      !entry.excluded.contains(m.assetID), (m.kind == .pin) == m.assetID.hasPrefix("pin:"),
                      m.method != "manual_pin" || m.kind == .pin,
                      (m.lat == nil) == (m.lon == nil) else { throw invalid }
                if let lat = m.lat, let lon = m.lon, !position(lat,lon) { throw invalid }
            }
            if let style = entry.style {
                guard style.name.utf8.count <= 4096, !style.name.utf8.contains(0) else { throw invalid }
                guard style.validNotes else { throw invalid }
                if style.hasNotes {
                    let times = Set(t.points.map(\.t))
                    guard (style.notes ?? []).allSatisfy({ note in
                        note.fixTime.map { times.contains($0) } ?? true
                    }) else { throw invalid }
                }
                if let cover = style.cover {
                    guard assets.contains(cover), !cover.hasPrefix("pin:") else { throw invalid }
                }
            }
            guard entry.excluded.allSatisfy({ valid($0) && !$0.hasPrefix("pin:") }) else { throw invalid }
        }
    }

    func encoded() throws -> Data {
        try validate()
        let payload = try JSONEncoder().encode(self)
        let bytes = try JSONEncoder().encode(Envelope(payload:payload,checksum:Data(SHA256.hash(data:payload))))
        guard bytes.count <= Self.limit else { throw Failure.size }
        return bytes
    }
    static func decode(_ data:Data) throws -> Self {
        guard data.count <= limit else { throw Failure.size }
        guard let envelope = try? JSONDecoder().decode(Envelope.self,from:data),
              Data(SHA256.hash(data:envelope.payload)) == envelope.checksum,
              let archive = try? JSONDecoder().decode(Self.self,from:envelope.payload) else { throw Failure.damaged }
        try archive.validate()
        return archive
    }
}
