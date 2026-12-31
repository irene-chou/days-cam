import PhotosUI
import SwiftUI

/// The system photo picker for 加入照片 (PRD 2.0 FR-17.7): the shared library,
/// several photos at once, images only.
struct PhotoPicker: UIViewControllerRepresentable {
    /// Called once with the picked assets' identifiers; empty when the user
    /// cancelled or picked nothing the app can address.
    var onPicked: ([String]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.selectionLimit = 0
        configuration.filter = .images
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPicked: ([String]) -> Void

        init(onPicked: @escaping ([String]) -> Void) {
            self.onPicked = onPicked
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onPicked(results.compactMap(\.assetIdentifier))
        }
    }
}

#if DEBUG
/// Debug UI tests cannot drive the system picker: `-UITestAddPhotosPick <n>`
/// puts `n` more photos in the in-memory library, outside every album, and
/// 加入照片 picks them without showing the picker (#805).
/// `-UITestAddPhotosDelay <seconds>` then holds the add open.
enum UITestAddPhotos {
    /// `uitest-pick-1…n`; `nil` without the argument.
    static func pickedIDs(arguments: [String] = ProcessInfo.processInfo.arguments) -> [String]? {
        guard let index = arguments.firstIndex(of: "-UITestAddPhotosPick"), arguments.indices.contains(index + 1),
              let count = Int(arguments[index + 1]), count > 0 else { return nil }
        return (1...count).map { "uitest-pick-\($0)" }
    }

    /// Seconds the add is held open; 0 without the argument.
    static func delay(arguments: [String] = ProcessInfo.processInfo.arguments) -> TimeInterval {
        guard let index = arguments.firstIndex(of: "-UITestAddPhotosDelay"), arguments.indices.contains(index + 1),
              let delay = Double(arguments[index + 1]) else { return 0 }
        return delay
    }
}
#endif
