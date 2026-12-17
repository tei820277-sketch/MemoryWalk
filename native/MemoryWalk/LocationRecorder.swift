import Foundation
import CoreLocation
import Combine
import SQLite3

struct RecorderError: Error { let message: String }

struct RecordedFix: Codable {
    let t: Double
    let lat: Double
    let lon: Double
    let accuracy: Double
    let gap: Bool
}
enum MarkerKind: String, Codable { case photo = "PHOTO", video = "VIDEO", pin = "PIN" }
struct PhotoMarker: Codable, Identifiable {
    let id: String
    let trip: String
    let assetID: String
    let t: Double
    let lat: Double?
    let lon: Double?
    let method: String
    var kind: MarkerKind = .photo
}
struct RecordedTrip: Codable, Identifiable {
    let id: String
    let start: Double
    let end: Double?
    var points: [RecordedFix]
    // Display index only. Never change recorded data or the route opened by ID.
    func atlasEvidence(_ markers: [AtlasVisit]) -> [AtlasVisit] {
        guard end != nil else { return [] }
        let fixes = points.filter {
            $0.t.isFinite && (0...100).contains($0.accuracy) &&
            CLLocationCoordinate2DIsValid(.init(latitude:$0.lat,longitude:$0.lon))
        }
        guard fixes.count >= 2 else { return [] }
        // Ground travel envelope, plus both reported uncertainties and 30 m jitter.
        func near(_ a: RecordedFix, _ b: RecordedFix) -> Bool {
            let limit = abs(a.t-b.t)*120 + a.accuracy + b.accuracy + 30
            return CLLocation(latitude:a.lat,longitude:a.lon).distance(from:
                CLLocation(latitude:b.lat,longitude:b.lon)) <= limit
        }
        // The store supplies chronological fixes. Track a coherent majority chain,
        // trying the best prefix and up to eight recent alternatives per fix.
        var length = Array(repeating:1,count:fixes.count)
        var parent = Array(repeating:-1,count:fixes.count)
        var best = 0
        for i in 1..<fixes.count {
            func extend(_ j:Int) {
                guard length[j]+1 > length[i], fixes[j].t < fixes[i].t,
                      near(fixes[j],fixes[i]) else { return }
                parent[i] = j
                length[i] = length[j]+1
            }
            extend(best)
            if length[i] <= length[best] {
                for j in stride(from:i-1,through:max(0,i-8),by:-1) where j != best {
                    extend(j)
                    if length[i] > length[best] { break }
                }
            }
            if length[i] > length[best] { best = i }
        }
        guard length[best] > fixes.count/2 else { return [] }
        var valid = [RecordedFix]()
        var cursor = best
        while cursor >= 0 {
            valid.append(fixes[cursor])
            cursor = parent[cursor]
        }
        valid.reverse()
        guard let first = valid.first else { return [] }
        var indexed = self
        indexed.points = valid
        var result = [AtlasVisit(trip:id,date:start,lat:first.lat,lon:first.lon,asset:nil,startOnly:true)]
        result.append(contentsOf:indexed.atlasSamples())
        // Keep remote media on its original journey without using it as travel evidence.
        for marker in markers {
            var lo = 0, hi = valid.count
            while lo < hi {
                let mid = (lo+hi)/2
                if valid[mid].t < marker.date { lo = mid+1 } else { hi = mid }
            }
            let m = RecordedFix(t:marker.date,lat:marker.lat,lon:marker.lon,accuracy:0,gap:false)
            guard marker.date.isFinite, CLLocationCoordinate2DIsValid(.init(latitude:m.lat,longitude:m.lon)) else { continue }
            let before = lo > 0 ? valid[lo-1] : nil
            let after = lo < valid.count ? valid[lo] : nil
            let closest = [before,after].compactMap { $0 }.min { abs($0.t-m.t) < abs($1.t-m.t) }
            guard let anchor = closest, abs(anchor.t-m.t) <= 15, near(m,anchor),
                  before.map({ near(m,$0) }) ?? true, after.map({ near(m,$0) }) ?? true else { continue }
            result.append(marker)
        }
        return result
    }
    // Membership hints only. Use real recorded fixes, never interpolate through a gap.
    func atlasSamples() -> [AtlasVisit] {
        guard end != nil, let first = points.first, let last = points.last else { return [] }
        var selected = [RecordedFix]()
        var anchor = CLLocation(latitude:first.lat,longitude:first.lon)
        for fix in points.dropFirst().dropLast() where fix.accuracy >= 0 && fix.accuracy <= 100 {
            let point = CLLocation(latitude:fix.lat,longitude:fix.lon)
            guard point.distance(from:anchor) >= 1000 else { continue }
            selected.append(fix)
            anchor = point
        }
        if selected.count > 12 {
            let stride = Double(selected.count-1)/11.0
            selected = (0..<12).map { selected[Int((Double($0)*stride).rounded())] }
        }
        if last.lat != first.lat || last.lon != first.lon { selected.append(last) }
        return selected.map { AtlasVisit(trip:id,date:$0.t,lat:$0.lat,lon:$0.lon,asset:nil,startOnly:true) }
    }
    var distance: Double {
        zip(points, points.dropFirst()).reduce(0) { sum, pair in
            let (a,b) = pair
            return sum + (b.gap ? 0 : CLLocation(latitude:a.lat,longitude:a.lon).distance(from:CLLocation(latitude:b.lat,longitude:b.lon)))
        }
    }
}

final class TripStore {
    private var db: OpaquePointer?
    init() throws {
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        guard sqlite3_open(dir.appendingPathComponent("memorywalk-native.sqlite").path, &db) == SQLITE_OK else { sqlite3_close(db); db = nil; throw RecorderError(message: "Database open failed") }
        do {
            try execute("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;")
            try migrate(in: dir)
            try installMediaExclusions()
        } catch { sqlite3_close(db); db = nil; throw error }
    }
    private func scalar(_ sql: String) throws -> Int {
        var result = 0
        try statement(sql) { s in
            guard sqlite3_step(s) == SQLITE_ROW, sqlite3_column_type(s,0) == SQLITE_INTEGER else {
                throw RecorderError(message:"Schema check failed")
            }
            result = Int(sqlite3_column_int64(s,0))
        }
        return result
    }

    private static let bootstrap = "CREATE TABLE IF NOT EXISTS trips(id TEXT PRIMARY KEY,start REAL NOT NULL,end REAL); CREATE UNIQUE INDEX IF NOT EXISTS one_active ON trips((1)) WHERE end IS NULL; CREATE TABLE IF NOT EXISTS photo_markers(id TEXT PRIMARY KEY,trip TEXT NOT NULL,asset TEXT NOT NULL,t REAL NOT NULL,lat REAL,lon REAL,method TEXT NOT NULL,UNIQUE(trip,asset)); CREATE TABLE IF NOT EXISTS fixes(trip TEXT NOT NULL,t REAL NOT NULL,lat REAL NOT NULL,lon REAL NOT NULL,accuracy REAL NOT NULL,gap INTEGER NOT NULL,PRIMARY KEY(trip,t));"
    private static let upgrade = """
    ALTER TABLE photo_markers ADD COLUMN kind TEXT NOT NULL DEFAULT 'PHOTO' CHECK(kind IN ('PHOTO','VIDEO','PIN'));
    UPDATE photo_markers SET kind='PIN' WHERE substr(asset,1,4)='pin:';
    PRAGMA user_version=1;
    """
    private static let invalidMarkers = """
    SELECT count(*) FROM photo_markers WHERE kind NOT IN ('PHOTO','VIDEO','PIN')
       OR (kind='PIN') <> (substr(asset,1,4)='pin:') OR asset=''
       OR (method='manual_pin' AND kind<>'PIN')
    """

    private func migrate(in dir: URL) throws {
        let version = try scalar("PRAGMA user_version")
        guard version == 0 || version == 1 else { throw RecorderError(message:"Unsupported database version") }
        let tables = try scalar("SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('trips','fixes','photo_markers')")
        if version == 1 {
            guard tables == 3, try scalar("SELECT count(*) FROM pragma_table_info('photo_markers') WHERE name='kind'") == 1 else {
                throw RecorderError(message:"Incomplete version 1 database")
            }
            return
        }
        let fresh = try scalar("SELECT count(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'") == 0
        guard fresh || tables == 3 else { throw RecorderError(message:"Incomplete legacy database") }
        if !fresh {
            let backup = dir.appendingPathComponent("R3-before-upgrade-\(UUID().uuidString).sqlite")
            try statement("VACUUM INTO ?") { s in self.bind(s,1,backup.path); try self.done(s) }
            try statement("ATTACH DATABASE ? AS prior") { s in self.bind(s,1,backup.path); try self.done(s) }
        }
        defer { if !fresh { try? execute("DETACH DATABASE prior") } }
        try execute("BEGIN IMMEDIATE")
        do {
            guard try scalar("PRAGMA main.user_version") == 0 else { throw RecorderError(message:"Database version changed") }
            if fresh { try execute(Self.bootstrap) }
            try execute(Self.upgrade)
            guard try scalar(Self.invalidMarkers) == 0 else { throw RecorderError(message:"Invalid marker type") }
            if !fresh {
                for (table, columns) in [("trips","id,start,end"), ("fixes","trip,t,lat,lon,accuracy,gap"), ("photo_markers","id,trip,asset,t,lat,lon,method")] {
                    let current = "SELECT \(columns) FROM main.\(table)"
                    let prior = "SELECT \(columns) FROM prior.\(table)"
                    guard try scalar("SELECT count(*) FROM main.\(table)") == scalar("SELECT count(*) FROM prior.\(table)"),
                          try scalar("SELECT EXISTS(\(current) EXCEPT \(prior))") == 0,
                          try scalar("SELECT EXISTS(\(prior) EXCEPT \(current))") == 0 else {
                        throw RecorderError(message:"Migration mismatch: \(table)")
                    }
                }
            }
            try execute("COMMIT")
        } catch { try? execute("ROLLBACK"); throw error }
    }
    deinit { sqlite3_close(db) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw RecorderError(message: String(cString: sqlite3_errmsg(db))) }
    }
    private func statement(_ sql: String, _ body: (OpaquePointer?) throws -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw RecorderError(message: "Prepare failed") }
        defer { sqlite3_finalize(stmt) }
        try body(stmt)
    }
    private func bind(_ s: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(s,index,value,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
    }
    private func done(_ s: OpaquePointer?) throws {
        guard sqlite3_step(s) == SQLITE_DONE else { throw RecorderError(message: String(cString: sqlite3_errmsg(db))) }
    }
    func active() throws -> (String, Double)? {
        var result: (String,Double)?
        try statement("SELECT id,start FROM trips WHERE end IS NULL") { s in
            let code = sqlite3_step(s)
            if code == SQLITE_ROW, let id = sqlite3_column_text(s,0) { result = (String(cString:id),sqlite3_column_double(s,1)) }
            else if code != SQLITE_DONE { throw RecorderError(message:"Active trip read failed") }
        }
        return result
    }
    func begin(_ id: String, _ time: Double) throws {
        try statement("INSERT INTO trips(id,start) VALUES(?,?)") { s in bind(s,1,id); sqlite3_bind_double(s,2,time); try done(s) }
    }
    func finish(_ id: String, _ time: Double) throws {
        try statement("UPDATE trips SET end=? WHERE id=? AND end IS NULL") { s in sqlite3_bind_double(s,1,time); bind(s,2,id); try done(s) }
    }
    func last(_ id: String) throws -> Double? {
        var result: Double?
        try statement("SELECT MAX(t) FROM fixes WHERE trip=?") { s in
            bind(s,1,id)
            guard sqlite3_step(s) == SQLITE_ROW else { throw RecorderError(message:"Last fix read failed") }
            if sqlite3_column_type(s,0) != SQLITE_NULL { result = sqlite3_column_double(s,0) }
        }
        return result
    }
    func trips() throws -> [RecordedTrip] {
        var rows: [(String,Double,Double?)] = []
        try statement("SELECT id,start,end FROM trips ORDER BY start DESC") { s in
            while true {
                let code = sqlite3_step(s)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW, let id = sqlite3_column_text(s,0) else { throw RecorderError(message:"Trip read failed") }
                rows.append((String(cString:id),sqlite3_column_double(s,1),sqlite3_column_type(s,2) == SQLITE_NULL ? nil : sqlite3_column_double(s,2)))
            }
        }
        return try rows.map { row in
            var points: [RecordedFix] = []
            try statement("SELECT t,lat,lon,accuracy,gap FROM fixes WHERE trip=? ORDER BY t") { s in
                bind(s,1,row.0)
                while true {
                    let code = sqlite3_step(s)
                    if code == SQLITE_DONE { break }
                    guard code == SQLITE_ROW else { throw RecorderError(message:"Fix read failed") }
                    points.append(RecordedFix(t:sqlite3_column_double(s,0),lat:sqlite3_column_double(s,1),lon:sqlite3_column_double(s,2),accuracy:sqlite3_column_double(s,3),gap:sqlite3_column_int(s,4) != 0))
                }
            }
            return RecordedTrip(id:row.0,start:row.1,end:row.2,points:points)
        }
    }
    func deleteTrip(_ id: String) throws { try deleteTrips([id]) }
    func deleteTrips(_ ids: Set<String>) throws {
        guard !ids.isEmpty else { return }
        try execute("BEGIN IMMEDIATE")
        do {
            for id in ids {
            try statement("DELETE FROM trips WHERE id=? AND end IS NOT NULL") { s in
                bind(s,1,id); try done(s)
            }
            guard sqlite3_changes(db) == 1 else { throw RecorderError(message:"Trip not completed or missing") }
            for table in ["fixes","photo_markers","media_exclusions"] {
                try statement("DELETE FROM "+table+" WHERE trip=?") { s in bind(s,1,id); try done(s) }
            }
            }
            try execute("COMMIT")
            for id in ids { UserDefaults.standard.removeObject(forKey:JourneyStyle.key(id)) }
        } catch { try? execute("ROLLBACK"); throw error }
    }
    func setMarkerLocation(_ id: String, trip: String, coordinate: CLLocationCoordinate2D) throws {
        guard CLLocationCoordinate2DIsValid(coordinate) else { throw RecorderError(message:"Invalid coordinate") }
        try statement("UPDATE photo_markers SET lat=?,lon=?,method='manual' WHERE id=? AND trip=?") { s in
            sqlite3_bind_double(s,1,coordinate.latitude); sqlite3_bind_double(s,2,coordinate.longitude)
            bind(s,3,id); bind(s,4,trip); try done(s)
            guard sqlite3_changes(db) == 1 else { throw RecorderError(message:"Marker missing") }
        }
    }
    private func installMediaExclusions() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS media_exclusions(trip TEXT NOT NULL,asset TEXT NOT NULL,PRIMARY KEY(trip,asset));
        CREATE TRIGGER IF NOT EXISTS clear_media_exclusion AFTER INSERT ON photo_markers
        WHEN NEW.kind IN ('PHOTO','VIDEO') BEGIN
          DELETE FROM media_exclusions WHERE trip=NEW.trip AND asset=NEW.asset;
        END;
        """)
    }

    func exclusions(_ trip: String) throws -> Set<String> {
        var ids = Set<String>()
        try statement("SELECT asset FROM media_exclusions WHERE trip=?") { s in
            bind(s,1,trip)
            while true {
                let code = sqlite3_step(s)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW, let id = sqlite3_column_text(s,0) else { throw RecorderError(message:"Exclusion read failed") }
                ids.insert(String(cString:id))
            }
        }
        return ids
    }

    func exclude(_ marker: PhotoMarker) throws {
        guard marker.kind != .pin, !marker.assetID.hasPrefix("pin:") else { throw RecorderError(message:"Protected pin") }
        try execute("BEGIN IMMEDIATE")
        do {
            try statement("DELETE FROM photo_markers WHERE trip=? AND id=? AND asset=? AND kind IN ('PHOTO','VIDEO')") { s in
                bind(s,1,marker.trip); bind(s,2,marker.id); bind(s,3,marker.assetID); try done(s)
                guard sqlite3_changes(db) == 1 else { throw RecorderError(message:"Marker missing") }
            }
            try statement("INSERT OR IGNORE INTO media_exclusions(trip,asset) VALUES(?,?)") { s in
                bind(s,1,marker.trip); bind(s,2,marker.assetID); try done(s)
            }
            try execute("COMMIT")
        } catch { try? execute("ROLLBACK"); throw error }
    }

    func clearDeletedMedia(_ ids: Set<String>) throws {
        guard !ids.isEmpty else { return }
        try execute("BEGIN IMMEDIATE")
        do {
            for sql in ["DELETE FROM photo_markers WHERE asset=? AND kind IN ('PHOTO','VIDEO')",
                        "DELETE FROM media_exclusions WHERE asset=?"] {
                try statement(sql) { s in
                    for id in ids where !id.isEmpty && !id.hasPrefix("pin:") {
                        sqlite3_reset(s); bind(s,1,id); try done(s)
                    }
                }
            }
            try execute("COMMIT")
        } catch { try? execute("ROLLBACK"); throw error }
    }

    func addPhoto(_ marker: PhotoMarker) throws {
        guard !marker.assetID.isEmpty, (marker.kind == .pin) == marker.assetID.hasPrefix("pin:") else { throw RecorderError(message:"Invalid marker identity") }
        try statement("INSERT INTO photo_markers(id,trip,asset,t,lat,lon,method,kind) SELECT ?,?,?,?,?,?,?,? WHERE EXISTS(SELECT 1 FROM trips WHERE id=?)") { s in
            bind(s,1,marker.id); bind(s,2,marker.trip); bind(s,3,marker.assetID)
            sqlite3_bind_double(s,4,marker.t)
            if let lat = marker.lat { sqlite3_bind_double(s,5,lat) } else { sqlite3_bind_null(s,5) }
            if let lon = marker.lon { sqlite3_bind_double(s,6,lon) } else { sqlite3_bind_null(s,6) }
            bind(s,7,marker.method); bind(s,8,marker.kind.rawValue); bind(s,9,marker.trip); try done(s)
            guard sqlite3_changes(db) == 1 else { throw RecorderError(message:"Trip missing") }
        }
    }
    func atlasVisits() throws -> [AtlasVisit] {
        var visits = [AtlasVisit]()
        try statement("""
        SELECT m.trip,m.t,m.lat,m.lon,CASE WHEN m.kind='PIN' THEN NULL ELSE m.asset END
        FROM photo_markers m JOIN trips t ON t.id=m.trip
        WHERE t.end IS NOT NULL AND m.lat IS NOT NULL AND m.lon IS NOT NULL
        """) { s in
            while true {
                let code = sqlite3_step(s)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW, let key = sqlite3_column_text(s,0) else { throw RecorderError(message:"Atlas read failed") }
                let asset = sqlite3_column_text(s,4).map { String(cString:$0) }
                visits.append(AtlasVisit(trip:String(cString:key),date:sqlite3_column_double(s,1),
                    lat:sqlite3_column_double(s,2),lon:sqlite3_column_double(s,3),asset:asset,startOnly:false))
            }
        }
        return visits
    }
    func photos(_ id: String) throws -> [PhotoMarker] {
        var rows: [PhotoMarker] = []
        try statement("SELECT id,asset,t,lat,lon,method,kind FROM photo_markers WHERE trip=? ORDER BY t") { s in
            bind(s,1,id)
            while true {
                let code = sqlite3_step(s)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW, let key = sqlite3_column_text(s,0), let asset = sqlite3_column_text(s,1), let method = sqlite3_column_text(s,5), let raw = sqlite3_column_text(s,6), let kind = MarkerKind(rawValue:String(cString:raw)) else { throw RecorderError(message:"Photo index read failed") }
                rows.append(PhotoMarker(id:String(cString:key),trip:id,assetID:String(cString:asset),t:sqlite3_column_double(s,2),lat:sqlite3_column_type(s,3) == SQLITE_NULL ? nil : sqlite3_column_double(s,3),lon:sqlite3_column_type(s,4) == SQLITE_NULL ? nil : sqlite3_column_double(s,4),method:String(cString:method),kind:kind))
            }
        }
        return rows
    }
    func snapshot() throws -> WalkArchive {
        guard try active() == nil else { throw WalkArchive.Failure.active }
        let entries = try trips().map { trip in
            let rows = try photos(trip.id)
            var style = JourneyStyle.read(trip.id)
            if let asset = style.cover, !rows.contains(where:{ $0.assetID == asset && $0.kind != .pin }) {
                style.cover = nil
            }
            return WalkArchive.Entry(trip:trip,markers:rows,excluded:try exclusions(trip.id),
                                     style:style.name.isEmpty && style.cover == nil && !style.hasNotes ? nil : style)
        }
        return WalkArchive(version:1,entries:entries)
    }

    func restore(_ archive: WalkArchive) throws -> Int {
        try archive.validate()
        try execute("BEGIN IMMEDIATE")
        do {
            guard try active() == nil else { throw WalkArchive.Failure.active }
            var count = 0
            var preferences = [(String,Data?)]()
            for entry in archive.entries {
                let t = entry.trip
                var exists = false
                try statement("SELECT EXISTS(SELECT 1 FROM trips WHERE id=?)") { s in
                    bind(s,1,t.id)
                    guard sqlite3_step(s) == SQLITE_ROW else { throw WalkArchive.Failure.conflict }
                    exists = sqlite3_column_int(s,0) != 0
                }
                if exists { continue }
                guard let end = t.end else { throw WalkArchive.Failure.damaged }
                try begin(t.id,t.start)
                try finish(t.id,end)
                try statement("INSERT INTO fixes(trip,t,lat,lon,accuracy,gap) VALUES(?,?,?,?,?,?)") { s in
                    for p in t.points {
                        sqlite3_reset(s)
                        bind(s,1,t.id)
                        sqlite3_bind_double(s,2,p.t)
                        sqlite3_bind_double(s,3,p.lat)
                        sqlite3_bind_double(s,4,p.lon)
                        sqlite3_bind_double(s,5,p.accuracy)
                        sqlite3_bind_int(s,6,p.gap ? 1 : 0)
                        try done(s)
                    }
                }
                for m in entry.markers { try addPhoto(m) }
                for id in entry.excluded {
                    try statement("INSERT INTO media_exclusions(trip,asset) VALUES(?,?)") { s in
                        bind(s,1,t.id); bind(s,2,id); try done(s)
                    }
                }
                let encoded = try entry.style.map { try JSONEncoder().encode($0) }
                preferences.append((JourneyStyle.key(t.id),encoded))
                count += 1
            }
            try execute("COMMIT")
            // A rejected or skipped entry must never change an existing title/cover.
            for (key,data) in preferences { UserDefaults.standard.set(data,forKey:key) }
            return count
        } catch { try? execute("ROLLBACK"); throw error }
    }

    func relink(_ marker: PhotoMarker, to asset: String) throws {
        guard marker.kind != .pin, !asset.isEmpty, !asset.hasPrefix("pin:"),
              !asset.utf8.contains(0), try !exclusions(marker.trip).contains(asset) else { throw WalkArchive.Failure.conflict }
        var style = JourneyStyle.read(marker.trip)
        let updateCover = style.cover == marker.assetID
        if updateCover { style.cover = asset }
        let data = updateCover ? try JSONEncoder().encode(style) : nil
        try statement("UPDATE photo_markers SET asset=? WHERE id=? AND trip=? AND asset=? AND kind=? AND kind!='PIN'") { s in
            bind(s,1,asset); bind(s,2,marker.id); bind(s,3,marker.trip)
            bind(s,4,marker.assetID); bind(s,5,marker.kind.rawValue)
            try done(s)
            guard sqlite3_changes(db) == 1 else { throw WalkArchive.Failure.conflict }
        }
        if let data { UserDefaults.standard.set(data,forKey:JourneyStyle.key(marker.trip)) }
    }

    func append(_ id: String, _ fix: CLLocation, gap: Bool) throws {
        try statement("INSERT INTO fixes(trip,t,lat,lon,accuracy,gap) VALUES(?,?,?,?,?,?)") { s in
            bind(s,1,id); sqlite3_bind_double(s,2,fix.timestamp.timeIntervalSince1970)
            sqlite3_bind_double(s,3,fix.coordinate.latitude); sqlite3_bind_double(s,4,fix.coordinate.longitude)
            sqlite3_bind_double(s,5,fix.horizontalAccuracy); sqlite3_bind_int(s,6,gap ? 1 : 0); try done(s)
        }
    }
}

@MainActor final class LocationRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var activeID: String?
    @Published private(set) var status = "Ready"
    @Published private(set) var lastFix: Date?
    @Published private(set) var trips: [RecordedTrip] = []
    @Published private(set) var readError: String?
    @Published private(set) var permission = "未知"
    func refresh() {
        do {
            guard let store else { throw RecorderError(message:"Storage unavailable") }
            trips = try store.trips()
            readError = nil
        } catch { readError = "資料讀取失敗：\(error)" }
    }
    private func updatePermission() {
        switch manager.authorizationStatus {
        case .authorizedAlways: permission = "永遠允許"
        case .authorizedWhenInUse: permission = "使用期間"
        case .denied, .restricted: permission = "未允許"
        default: permission = "尚未設定"
        }
    }
    private let manager = CLLocationManager()
    private var store: TripStore?
    private var started: Double = 0
    private var last: Double?
    private var interrupted = false
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .other
        do {
            let db = try TripStore(); store = db
            if let (id,time) = try db.active() {
                activeID = id; started = time; last = try db.last(id)
                lastFix = last.map { Date(timeIntervalSince1970:$0) }
                interrupted = true; status = "Recovered trip; resume required"
            }
        } catch { status = "Storage error: \(error)" }
        updatePermission(); refresh()
    }
    func deleteTrip(_ id: String) throws {
        guard id != activeID, let store else { throw RecorderError(message:"Cannot delete active trip or unavailable storage") }
        try store.deleteTrip(id); refresh()
    }
    func deleteTrips(_ ids: Set<String>) throws {
        guard let store, !ids.contains(activeID ?? "") else { throw RecorderError(message:"Cannot delete active trip") }
        try store.deleteTrips(ids); refresh()
    }
    func photos(_ id: String) throws -> [PhotoMarker] {
        guard let store else { throw RecorderError(message:"Storage unavailable") }
        return try store.photos(id)
    }
    func markCurrentPosition() throws {
        guard let store, status == "Recording", let id = activeID,
              let p = trips.first(where: {$0.id == id})?.points.last,
              abs(Date().timeIntervalSince1970-p.t) <= 5, p.accuracy <= 50, !p.gap else {
            throw RecorderError(message:"目前沒有可靠定位，請稍後再試")
        }
        let key = UUID().uuidString
        try store.addPhoto(PhotoMarker(id:key,trip:id,assetID:"pin:"+key,t:p.t,lat:p.lat,lon:p.lon,method:"manual_pin",kind:.pin))
    }
    func correctMarker(_ marker: PhotoMarker, coordinate: CLLocationCoordinate2D) throws {
        guard let store else { throw RecorderError(message:"Storage unavailable") }
        try store.setMarkerLocation(marker.id,trip:marker.trip,coordinate:coordinate)
    }
    func exclusions(_ id: String) throws -> Set<String> {
        guard let store else { throw RecorderError(message:"Storage unavailable") }
        return try store.exclusions(id)
    }
    func exclude(_ marker: PhotoMarker) throws {
        guard let store else { throw RecorderError(message:"Storage unavailable") }
        try store.exclude(marker)
    }
    func clearDeletedMedia(_ ids: Set<String>) throws {
        guard let store else { throw RecorderError(message:"Storage unavailable") }
        try store.clearDeletedMedia(ids)
    }
    func atlasVisits() throws -> [AtlasVisit] {
        guard let store else { throw RecorderError(message:"Storage unavailable") }
        return try store.atlasVisits()
    }
    func addReviewedMedia(_ marker: PhotoMarker) throws {
        guard let store, marker.kind != .pin, !marker.assetID.hasPrefix("pin:"),
              let trip = trips.first(where: { $0.id == marker.trip }), let end = trip.end,
              marker.t >= trip.start, marker.t <= end else { throw RecorderError(message:"Invalid media association") }
        try store.addPhoto(marker)
    }
    func associatePhoto(tripID: String, assetID: String, time: Date, location: CLLocation?, allowTimeMatch: Bool = true) throws {
        guard let store, let trip = trips.first(where: { $0.id == tripID }), !assetID.isEmpty else { throw RecorderError(message:"Trip or photo unavailable") }
        let t = time.timeIntervalSince1970
        guard t.isFinite else { throw RecorderError(message:"Invalid photo time") }
        var coordinate: CLLocationCoordinate2D?
        var method = "unknown"
        if let location, CLLocationCoordinate2DIsValid(location.coordinate) {
            coordinate = location.coordinate; method = "photo_gps"
        } else if allowTimeMatch, t >= trip.start, t <= (trip.end ?? Date().timeIntervalSince1970),
                  let p = trip.points.min(by: { abs($0.t-t) < abs($1.t-t) }),
                  abs(p.t-t) <= 15, p.accuracy <= 50, !p.gap,
                  !zip(trip.points,trip.points.dropFirst()).contains(where: { pair in
                      let (a,b) = pair
                      return (b.gap || b.t-a.t > 15) && t > a.t && t <= b.t
                  }),
                  !trip.points.contains(where: { $0.gap && $0.t > min(t,p.t) && $0.t <= max(t,p.t) }),
                  t <= (trip.points.last?.t ?? -.infinity) {
            coordinate = CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon); method = "time_match"
        }
        try store.addPhoto(PhotoMarker(id:UUID().uuidString,trip:tripID,assetID:assetID,t:t,lat:coordinate?.latitude,lon:coordinate?.longitude,method:method))
    }
    func snapshot() throws -> WalkArchive {
        guard let store else { throw WalkArchive.Failure.conflict }
        return try store.snapshot()
    }
    func restore(_ archive: WalkArchive) throws -> Int {
        guard let store else { throw WalkArchive.Failure.conflict }
        let count = try store.restore(archive)
        refresh()
        return count
    }
    func relink(_ marker:PhotoMarker,to asset:String) throws {
        guard let store else { throw WalkArchive.Failure.conflict }
        try store.relink(marker,to:asset)
    }
    func requestPermission() { manager.requestWhenInUseAuthorization() }
    func requestAlwaysPermission() { manager.requestAlwaysAuthorization() }
    private var authorized: Bool { manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse }
    private var gate = FixGate()
    func pause() {
        guard activeID != nil, gate.since != nil else { return }
        gate.stop()
        manager.stopUpdatingLocation()
        interrupted = true
        status = "Paused"
    }
    func startOrResume() {
        guard authorized, let store else { status = "Location permission or storage unavailable"; return }
        do {
            if activeID == nil {
                let id = UUID().uuidString; let now = Date().timeIntervalSince1970
                try store.begin(id,now); activeID = id; started = now; last = nil; lastFix = nil; interrupted = false
            }
            gate.start(interrupted ? Date().timeIntervalSince1970 : started)
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            manager.startUpdatingLocation(); status = "Recording"; if !trips.contains(where: { $0.id == activeID }) { refresh() }
        } catch { status = "Start failed: \(error)" }
    }
    func stop() {
        gate.stop()
        manager.stopUpdatingLocation()
        guard let id = activeID, let store else { return }
        do { try store.finish(id,Date().timeIntervalSince1970); activeID = nil; status = "Saved"; refresh() }
        catch { interrupted = true; status = "Save failed; trip retained: \(error)" }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updatePermission()
        if !authorized && activeID != nil { gate.stop(); manager.stopUpdatingLocation(); interrupted = true; status = "Location permission unavailable" }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard gate.since != nil else { return }
        interrupted = true; status = "Location interrupted: \(error.localizedDescription)"
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let id = activeID, let store else { return }
        guard gate.since != nil else { return }
        var accepted = [RecordedFix]()
        for fix in locations.sorted(by: { $0.timestamp < $1.timestamp }) {
            let t = fix.timestamp.timeIntervalSince1970
            guard gate.permits(t), t >= started, t > (last ?? -.infinity), fix.horizontalAccuracy >= 0, CLLocationCoordinate2DIsValid(fix.coordinate) else { continue }
            do {
                let gap = interrupted || (last.map { t - $0 > 15 } ?? false)
                try store.append(id,fix,gap:gap)
                accepted.append(RecordedFix(t:t,lat:fix.coordinate.latitude,lon:fix.coordinate.longitude,accuracy:fix.horizontalAccuracy,gap:gap))
                last = t; lastFix = fix.timestamp; interrupted = false; status = "Recording"
            } catch { gate.stop(); manager.stopUpdatingLocation(); interrupted = true; status = "Storage failed; recording suspended: \(error)"; break }
        }
        guard !accepted.isEmpty else { return }
        if let index = trips.firstIndex(where: { $0.id == id }) {
            trips[index].points.append(contentsOf:accepted)
        } else {
            refresh() // Reconcile only when the active trip is absent from memory.
        }
    }
}
