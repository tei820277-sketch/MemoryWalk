import Foundation
import Photos
import Combine

final class LibraryObserver: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var generation = 0
    private var registered = false
    func start() {
        guard !registered, PHPhotoLibrary.authorizationStatus(for:.readWrite) == .authorized else { return }
        PHPhotoLibrary.shared().register(self)
        registered = true
    }
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in self?.generation += 1 }
    }
    deinit { if registered { PHPhotoLibrary.shared().unregisterChangeObserver(self) } }
}

enum LibraryDelta {
    static let key = "memorywalk.photoHistory.v1"
    static func read(_ data: Data?) async throws -> (Set<String>, Data, Bool) {
        let library = PHPhotoLibrary.shared()
        var token = library.currentChangeToken
        var deleted = Set<String>()
        var reset = false
        if let data {
            do {
                guard let before = try NSKeyedUnarchiver.unarchivedObject(ofClass:PHPersistentChangeToken.self,from:data)
                else { throw RecorderError(message:"Invalid history token") }
                token = before
                for change in try library.fetchPersistentChanges(since:before) {
                    try Task.checkCancellation()
                    let details = try change.changeDetails(for:.asset)
                    deleted.formUnion(details.deletedLocalIdentifiers)
                    deleted.subtract(details.insertedLocalIdentifiers)
                    deleted.subtract(details.updatedLocalIdentifiers)
                    token = change.changeToken
                }
            } catch PHPhotosError.persistentChangeTokenExpired, PHPhotosError.persistentChangeDetailsUnavailable {
                deleted.removeAll()
                token = library.currentChangeToken
                reset = true
            }
        }
        if !deleted.isEmpty {
            let options = PHFetchOptions()
            options.includeHiddenAssets = true
            options.includeAllBurstAssets = true
            let restored = PHAsset.fetchAssets(withLocalIdentifiers:Array(deleted),options:options)
            for i in 0..<restored.count { deleted.remove(restored.object(at:i).localIdentifier) }
        }
        return (deleted,try NSKeyedArchiver.archivedData(withRootObject:token,requiringSecureCoding:true),reset)
    }
}
