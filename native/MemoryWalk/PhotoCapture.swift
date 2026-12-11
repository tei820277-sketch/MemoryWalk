import SwiftUI
import UIKit
import Photos
import CoreLocation
import ImageIO

enum PhotoCaptureError: LocalizedError {
    case permission, missingAsset, saveFailed
    var errorDescription: String? {
        switch self {
        case .permission: return "請允許相簿存取"
        case .missingAsset: return "無法取得照片索引"
        case .saveFailed: return "照片儲存失敗"
        }
    }
}

@MainActor enum PhotoLibrary {
    static func authorize() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw PhotoCaptureError.permission }
    }
    static func save(_ image: UIImage, time: Date) async throws -> String {
        try await authorize()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            var identifier: String?
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetChangeRequest.creationRequestForAsset(from: image)
                request.creationDate = time
                identifier = request.placeholderForCreatedAsset?.localIdentifier
            }, completionHandler: { success, error in
                if let error { continuation.resume(throwing: error) }
                else if success, let identifier { continuation.resume(returning: identifier) }
                else { continuation.resume(throwing: PhotoCaptureError.saveFailed) }
            })
        }
    }
    static func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }
}

struct NativeCamera: UIViewControllerRepresentable {
    let completion: (UIImage?, Date, Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (UIImage?, Date, Bool) -> Void
        init(_ completion: @escaping (UIImage?, Date, Bool) -> Void) { self.completion = completion }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil, Date(), false) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let now = Date()
            let metadata = info[.mediaMetadata] as? [String: Any]
            let exif = metadata?[kCGImagePropertyExifDictionary as String] as? [String: Any]
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier:"en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT:0)
            formatter.isLenient = false
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
            var capture: Date?
            if let stamp = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String,
               let offset = exif?["OffsetTimeOriginal"] as? String,
               offset.range(of:"^[+-][0-9]{2}:[0-9]{2}$",options:.regularExpression) != nil {
                capture = formatter.date(from:stamp+offset)
            }
            let reliable = capture.map { $0 <= now && now.timeIntervalSince($0) <= 600 } ?? false
            completion(info[.originalImage] as? UIImage, reliable ? (capture ?? now) : now, reliable)
        }
    }
}
