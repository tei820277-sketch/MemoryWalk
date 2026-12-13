import Foundation
import CryptoKit

struct FixGate {
    private(set) var since: Double?
    mutating func start(_ t: Double) { since = t }
    mutating func stop() { since = nil }
    func permits(_ time: Double) -> Bool { since.map { time >= $0 } ?? false }
}

struct AtlasName: Codable, Equatable {
    let path: [String]
    let label: String
    var scales: [Double]? = nil
    var address: [String]? = nil
}

struct AtlasNameCache {
    let root: URL
    private func file(_ key:String) -> URL {
        let digest = SHA256.hash(data:Data(key.utf8)).map { String(format:"%02x",$0) }.joined()
        return root.appendingPathComponent(digest)
    }
    func read(_ key:String) -> AtlasName? {
        guard let data = try? Data(contentsOf:file(key)) else { return nil }
        return try? JSONDecoder().decode(AtlasName.self,from:data)
    }
    func write(_ value:AtlasName, key:String) throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try JSONEncoder().encode(value).write(to:file(key),options:.atomic)
    }
    static func next(pending:Set<Int>, preferred:[Int], visible:[Int]) -> Int? {
        preferred.first(where:pending.contains) ?? visible.first(where:pending.contains) ?? pending.min()
    }
}

enum MediaVisibility {
    static func eligible(_ visits:[AtlasVisit], available:Set<String>) -> [AtlasVisit] {
        let valid = visits.filter { !$0.startOnly && ($0.asset.map(available.contains) ?? true) }
        let represented = Set(valid.map { $0.trip })
        return valid + visits.filter { $0.startOnly && !represented.contains($0.trip) }
    }
}
