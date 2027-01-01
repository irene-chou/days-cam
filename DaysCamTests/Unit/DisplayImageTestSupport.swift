import UIKit
@testable import DaysCam

extension AsyncThrowingStream where Element == DisplayImageUpdate, Failure == Error {
    /// Every delivery, and the error the read ended with, if any.
    func collected() async -> (updates: [DisplayImageUpdate], error: Error?) {
        var updates: [DisplayImageUpdate] = []
        do {
            for try await update in self { updates.append(update) }
            return (updates, nil)
        } catch {
            return (updates, error)
        }
    }

    /// The final image; `nil` when the read failed.
    func finalImage() async -> UIImage? {
        await collected().updates.last { $0.isFinal }?.image
    }
}

extension PhotoDetailModel {
    /// The final image of `pageImageUpdates`; `nil` when it cannot load.
    func pageImage(for photo: RecordPhoto, targetSize: CGSize) async -> UIImage? {
        await pageImageUpdates(for: photo, targetSize: targetSize).finalImage()
    }
}

extension BatchExportModel {
    /// The final image of `previewImageUpdates`; `nil` when it cannot load.
    func previewImage(for photo: RecordPhoto, targetSize: CGSize) async -> UIImage? {
        await previewImageUpdates(for: photo, targetSize: targetSize).finalImage()
    }
}

/// A stand-in for `DisplayImageLoader`'s sleep that ends when the test says.
final class ManualSleep: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var requested: [TimeInterval] = []

    /// The durations asked for so far.
    var requests: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return requested }

    func sleep(_ seconds: TimeInterval) async {
        await withCheckedContinuation { continuation in
            lock.lock()
            requested.append(seconds)
            waiting.append(continuation)
            lock.unlock()
        }
    }

    /// Ends every sleep that is waiting.
    func wake() {
        lock.lock()
        let due = waiting
        waiting = []
        lock.unlock()
        due.forEach { $0.resume() }
    }
}
