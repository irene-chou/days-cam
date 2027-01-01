import SwiftUI
import UIKit

/// What one image slot shows while its photo is read for the screen (#810):
/// the viewer's page, the export sheet's carousel and the 文字樣式 preview.
///
/// A read that has nothing to show after `spinnerDelay` gets a spinner, so a
/// photo already on the phone never flashes one. A low-resolution stand-in
/// counts as something to show; the final image then takes its place. A read
/// that fails shows `failedMessage` instead of staying blank.
///
/// The images here are for the screen only. Nothing reads them back to
/// export: that goes through `RecordAlbumLibrary.fullImage`.
@MainActor
final class DisplayImageLoader: ObservableObject {
    /// How long a read may run with nothing to show before the spinner.
    static let spinnerDelay: TimeInterval = 0.3
    /// What a slot says when its photo cannot be read.
    static let failedMessage = "無法載入照片"
    /// What VoiceOver hears on the spinner.
    static let loadingLabel = "照片載入中"
    /// The image's accessibility value while it is the stand-in.
    static let lowResolutionValue = "低解析度預覽"

    /// The image to show; `nil` before the first delivery and after a failure.
    @Published private(set) var image: UIImage?
    /// Whether `image` is the final one, not a low-resolution stand-in.
    @Published private(set) var isFinal = false
    /// The read has run `spinnerDelay` with nothing to show.
    @Published private(set) var showsSpinner = false
    /// The last read ended without an image to show.
    @Published private(set) var failed = false

    private let sleep: @Sendable (TimeInterval) async -> Void
    /// The photo `image` is of.
    private var shownSubject: String?
    /// Counts the reads, so one that was replaced changes nothing.
    private var generation = 0

    /// - Parameter sleep: Waits that many seconds; replaceable so tests
    ///   decide when `spinnerDelay` is over.
    init(sleep: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }) {
        self.sleep = sleep
    }

    /// Shows the deliveries of `updates`, a read of the photo `subject`.
    ///
    /// An image of another photo stays up until the new one has something to
    /// show or the spinner takes over, so stepping between photos already on
    /// the phone does not blink. A sharp image of the same photo is kept
    /// through a re-read (another style, a larger size): neither a stand-in
    /// nor a failure replaces it.
    func load(subject: String, updates: AsyncThrowingStream<DisplayImageUpdate, Error>) async {
        generation += 1
        let generation = generation
        if failed { failed = false }

        let timer = Task { [weak self, sleep] in
            await sleep(Self.spinnerDelay)
            guard !Task.isCancelled, let self, self.generation == generation else { return }
            self.spinnerDelayPassed(subject: subject)
        }
        defer { timer.cancel() }

        do {
            for try await update in updates {
                guard !Task.isCancelled, self.generation == generation else { return }
                if !update.isFinal, shownSubject == subject, isFinal { continue }
                image = update.image
                isFinal = update.isFinal
                shownSubject = subject
                hideSpinner()
                if update.isFinal { return }
            }
        } catch {
            // Falls through: a read that ends without its final image failed.
        }
        guard !Task.isCancelled, self.generation == generation else { return }
        fail(subject: subject)
    }

    private func spinnerDelayPassed(subject: String) {
        guard shownSubject != subject, !failed else { return }
        clearImage()
        showsSpinner = true
    }

    private func fail(subject: String) {
        if shownSubject == subject, isFinal { return }
        clearImage()
        hideSpinner()
        failed = true
    }

    /// Published only when it changes, so a view is not redrawn for nothing.
    private func hideSpinner() {
        if showsSpinner { showsSpinner = false }
    }

    private func clearImage() {
        image = nil
        isFinal = false
        shownSubject = nil
    }
}

extension AsyncThrowingStream where Element == DisplayImageUpdate, Failure == Error {
    /// The same deliveries with each image passed through `transform`, such
    /// as the bake of a record's overlay; a failure passes through as it is.
    func mappingImages(_ transform: @escaping @MainActor (UIImage) async -> UIImage)
        -> AsyncThrowingStream<DisplayImageUpdate, Error> {
        let source = self
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    for try await update in source {
                        let image = await transform(update.image)
                        continuation.yield(DisplayImageUpdate(image: image, isFinal: update.isFinal))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// The spinner or the failure message of an image slot, centered where the
/// image goes; nothing while the slot has an image or the read is young.
///
/// Identifiers: `<identifierPrefix>Loading` and `<identifierPrefix>LoadFailed`.
struct ImageLoadStatusView: View {
    @ObservedObject var loader: DisplayImageLoader
    /// The color of the spinner, icon and text, a token of the screen.
    let color: Color
    let identifierPrefix: String

    var body: some View {
        if loader.failed {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 22))
                Text(DisplayImageLoader.failedMessage)
                    .font(.system(size: 13.5))
                    .multilineTextAlignment(.center)
            }
            .foregroundColor(color)
            .padding(8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DisplayImageLoader.failedMessage)
            .accessibilityIdentifier("\(identifierPrefix)LoadFailed")
        } else if loader.showsSpinner {
            ProgressView()
                .tint(color)
                .accessibilityLabel(DisplayImageLoader.loadingLabel)
                .accessibilityIdentifier("\(identifierPrefix)Loading")
        }
    }
}
