import SwiftUI
import UIKit
import Photos
import CoreLocation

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
    let completion: (UIImage?, Date) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (UIImage?, Date) -> Void
        init(_ completion: @escaping (UIImage?, Date) -> Void) { self.completion = completion }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil, Date()) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            completion(info[.originalImage] as? UIImage, Date())
        }
    }
}
