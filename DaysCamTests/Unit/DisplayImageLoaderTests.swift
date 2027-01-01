import Combine
import UIKit
import XCTest
@testable import DaysCam

/// #810 acceptance 3–7 at the model level: when an image slot shows its
/// spinner, a low-resolution stand-in, the final image or the failure, with
/// the 0.3 second wait under the test's control.
@MainActor
final class DisplayImageLoaderTests: XCTestCase {
    private typealias Updates = AsyncThrowingStream<DisplayImageUpdate, Error>

    private func image(_ side: CGFloat) -> UIImage { ExportLibrary.image(width: side, height: side) }

    private func makeStream() -> (Updates, Updates.Continuation) {
        var continuation: Updates.Continuation?
        let stream = Updates { continuation = $0 }
        guard let continuation else { fatalError("the stream's continuation is set at once") }
        return (stream, continuation)
    }

    /// Yields until `condition` holds, failing after a while.
    private func until(_ condition: () -> Bool, _ message: String = "condition never held",
                       file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail(message, file: file, line: line)
    }

    /// Lets the tasks already scheduled on the main actor run.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    /// Every value `showsSpinner` took, the first included.
    private func spinnerHistory(of loader: DisplayImageLoader) -> (() -> [Bool], AnyCancellable) {
        var values: [Bool] = []
        let subscription = loader.$showsSpinner.sink { values.append($0) }
        return ({ values }, subscription)
    }

    func testTheSpinnerWaitsThreeTenthsOfASecond() {
        XCTAssertEqual(DisplayImageLoader.spinnerDelay, 0.3)
        XCTAssertEqual(DisplayImageLoader.failedMessage, "無法載入照片")
    }

    /// 3: nothing to show once the wait is over: the spinner comes up, and
    /// goes when the image arrives.
    func testSpinnerShowsAfterTheWaitAndGoesWithTheImage() async {
        let sleep = ManualSleep()
        let loader = DisplayImageLoader(sleep: sleep.sleep)
        let (stream, continuation) = makeStream()
        let load = Task { await loader.load(subject: "a", updates: stream) }

        await until({ sleep.requests == [0.3] }, "the loader waits 0.3 seconds")
        XCTAssertFalse(loader.showsSpinner, "3 no spinner before the wait is over")
        XCTAssertNil(loader.image)

        sleep.wake()
        await until({ loader.showsSpinner }, "3 the spinner shows after the wait")
        XCTAssertFalse(loader.failed)

        let final = image(40)
        continuation.yield(DisplayImageUpdate(image: final, isFinal: true))
        continuation.finish()
        await load.value
        XCTAssertFalse(loader.showsSpinner, "3 the spinner goes once the image is up")
        XCTAssertTrue(loader.image === final)
        XCTAssertTrue(loader.isFinal)
        XCTAssertFalse(loader.failed)
    }

    /// 7: an image that arrives within the wait never shows the spinner,
    /// not even when the wait ends afterwards.
    func testAnImageWithinTheWaitNeverShowsTheSpinner() async {
        let sleep = ManualSleep()
        let loader = DisplayImageLoader(sleep: sleep.sleep)
        let (history, subscription) = spinnerHistory(of: loader)
        defer { subscription.cancel() }
        let (stream, continuation) = makeStream()
        let load = Task { await loader.load(subject: "a", updates: stream) }
        await until({ sleep.requests.count == 1 })

        continuation.yield(DisplayImageUpdate(image: image(40), isFinal: true))
        continuation.finish()
        await load.value
        sleep.wake()
        await settle()

        XCTAssertNotNil(loader.image)
        XCTAssertFalse(history().contains(true), "7 the spinner was never on: \(history())")
    }

    /// 4: a low-resolution stand-in is something to show: no spinner while
    /// the final image is still coming, and the final one replaces it.
    func testALowResolutionImageKeepsTheSpinnerAway() async {
        let sleep = ManualSleep()
        let loader = DisplayImageLoader(sleep: sleep.sleep)
        let (history, subscription) = spinnerHistory(of: loader)
        defer { subscription.cancel() }
        let (stream, continuation) = makeStream()
        let load = Task { await loader.load(subject: "a", updates: stream) }
        await until({ sleep.requests.count == 1 })

        let low = image(5)
        continuation.yield(DisplayImageUpdate(image: low, isFinal: false))
        await until({ loader.image === low }, "4 the stand-in shows")
        XCTAssertFalse(loader.isFinal, "4 marked as not final")
        sleep.wake()
        await settle()
        XCTAssertTrue(loader.image === low, "the wait ending keeps the stand-in")

        let final = image(40)
        continuation.yield(DisplayImageUpdate(image: final, isFinal: true))
        continuation.finish()
        await load.value
        XCTAssertTrue(loader.image === final, "4 the final image takes over")
        XCTAssertTrue(loader.isFinal)
        XCTAssertFalse(history().contains(true), "4 the spinner was never on: \(history())")
    }

    /// 5: a read that throws shows the failure, with no spinner and no image.
    func testAFailedReadShowsTheFailure() async {
        let sleep = ManualSleep()
        let loader = DisplayImageLoader(sleep: sleep.sleep)
        let (stream, continuation) = makeStream()
        let load = Task { await loader.load(subject: "a", updates: stream) }
        await until({ sleep.requests.count == 1 })
        sleep.wake()
        await until({ loader.showsSpinner })

        continuation.finish(throwing: RecordAlbumError.imageUnavailable)
        await load.value
        XCTAssertTrue(loader.failed, "5")
        XCTAssertFalse(loader.showsSpinner, "5 the spinner is gone")
        XCTAssertNil(loader.image)
    }

    /// 5: a stand-in whose final image never comes is a failure too, and
    /// the blurry image does not stay up as if it were the photo.
    func testAFailureAfterTheStandInShowsTheFailure() async {
        let loader = DisplayImageLoader(sleep: ManualSleep().sleep)
        let (stream, continuation) = makeStream()
        continuation.yield(DisplayImageUpdate(image: image(5), isFinal: false))
        continuation.finish(throwing: RecordAlbumError.imageUnavailable)
        await loader.load(subject: "a", updates: stream)
        XCTAssertTrue(loader.failed)
        XCTAssertNil(loader.image)
        XCTAssertFalse(loader.isFinal)
    }

    /// A read that ends without a final image, and without an error, failed.
    func testAReadThatEndsWithoutAFinalImageFailed() async {
        let loader = DisplayImageLoader(sleep: ManualSleep().sleep)
        let (stream, continuation) = makeStream()
        continuation.finish()
        await loader.load(subject: "a", updates: stream)
        XCTAssertTrue(loader.failed)
    }

    /// A failure clears when the photo is read again and loads.
    func testReadingAgainClearsTheFailure() async {
        let loader = DisplayImageLoader(sleep: ManualSleep().sleep)
        let (failing, failingContinuation) = makeStream()
        failingContinuation.finish(throwing: RecordAlbumError.imageUnavailable)
        await loader.load(subject: "a", updates: failing)
        XCTAssertTrue(loader.failed)

        let (stream, continuation) = makeStream()
        continuation.yield(DisplayImageUpdate(image: image(40), isFinal: true))
        continuation.finish()
        await loader.load(subject: "a", updates: stream)
        XCTAssertFalse(loader.failed)
        XCTAssertNotNil(loader.image)
    }

    /// A re-read of the photo on show (another style, a larger size) keeps
    /// the sharp image: no stand-in, no spinner and no failure replaces it.
    func testASharpImageIsKeptThroughAReRead() async {
        let sleep = ManualSleep()
        let loader = DisplayImageLoader(sleep: sleep.sleep)
        let sharp = image(40)
        let (first, firstContinuation) = makeStream()
        firstContinuation.yield(DisplayImageUpdate(image: sharp, isFinal: true))
        firstContinuation.finish()
        await loader.load(subject: "a", updates: first)

        let (second, secondContinuation) = makeStream()
        let load = Task { await loader.load(subject: "a", updates: second) }
        await until({ sleep.requests.count == 2 })
        secondContinuation.yield(DisplayImageUpdate(image: image(5), isFinal: false))
        sleep.wake()
        await settle()
        XCTAssertTrue(loader.image === sharp, "the stand-in does not replace the sharp image")
        XCTAssertTrue(loader.isFinal)
        XCTAssertFalse(loader.showsSpinner)

        secondContinuation.finish(throwing: RecordAlbumError.imageUnavailable)
        await load.value
        XCTAssertTrue(loader.image === sharp, "nor does a failure")
        XCTAssertFalse(loader.failed)

        let sharper = image(80)
        let (third, thirdContinuation) = makeStream()
        thirdContinuation.yield(DisplayImageUpdate(image: sharper, isFinal: true))
        thirdContinuation.finish()
        await loader.load(subject: "a", updates: third)
        XCTAssertTrue(loader.image === sharper, "a new final image does")
    }

    /// Another photo: the old image stays through the wait, so photos already
    /// on the phone do not blink; once the wait is over the spinner replaces
    /// it, so a slow photo never shows under another photo's image.
    func testAnotherPhotosImageStaysOnlyThroughTheWait() async {
        let sleep = ManualSleep()
        let loader = DisplayImageLoader(sleep: sleep.sleep)
        let old = image(40)
        let (first, firstContinuation) = makeStream()
        firstContinuation.yield(DisplayImageUpdate(image: old, isFinal: true))
        firstContinuation.finish()
        await loader.load(subject: "a", updates: first)

        let (second, secondContinuation) = makeStream()
        let load = Task { await loader.load(subject: "b", updates: second) }
        await until({ sleep.requests.count == 2 })
        XCTAssertTrue(loader.image === old, "kept through the wait")
        XCTAssertFalse(loader.showsSpinner)

        sleep.wake()
        await until({ loader.showsSpinner }, "the spinner takes over")
        XCTAssertNil(loader.image, "the other photo's image is gone")

        let new = image(60)
        secondContinuation.yield(DisplayImageUpdate(image: new, isFinal: true))
        secondContinuation.finish()
        await load.value
        XCTAssertTrue(loader.image === new)
        XCTAssertFalse(loader.showsSpinner)
    }

    /// A read that was replaced by a newer one changes nothing afterwards.
    func testAReplacedReadChangesNothing() async {
        let sleep = ManualSleep()
        let loader = DisplayImageLoader(sleep: sleep.sleep)
        let (stale, staleContinuation) = makeStream()
        let staleLoad = Task { await loader.load(subject: "a", updates: stale) }
        await until({ sleep.requests.count == 1 })

        let (current, currentContinuation) = makeStream()
        let wanted = image(60)
        currentContinuation.yield(DisplayImageUpdate(image: wanted, isFinal: true))
        currentContinuation.finish()
        await loader.load(subject: "b", updates: current)

        staleContinuation.yield(DisplayImageUpdate(image: image(40), isFinal: true))
        staleContinuation.finish(throwing: RecordAlbumError.imageUnavailable)
        await staleLoad.value
        sleep.wake()
        await settle()
        XCTAssertTrue(loader.image === wanted)
        XCTAssertFalse(loader.failed)
        XCTAssertFalse(loader.showsSpinner)
    }

    /// `mappingImages` passes every delivery through, keeps which is final,
    /// and hands a failure on.
    func testMappingKeepsTheOrderTheFinalMarkAndTheFailure() async {
        let (stream, continuation) = makeStream()
        continuation.yield(DisplayImageUpdate(image: image(5), isFinal: false))
        continuation.yield(DisplayImageUpdate(image: image(40), isFinal: true))
        continuation.finish()
        let marked = image(99)
        var sources: [CGFloat] = []
        let mapped = await stream.mappingImages { source in
            sources.append(source.size.width)
            return marked
        }.collected()
        XCTAssertEqual(sources, [5, 40])
        XCTAssertEqual(mapped.updates.map(\.isFinal), [false, true])
        XCTAssertTrue(mapped.updates.allSatisfy { $0.image === marked })
        XCTAssertNil(mapped.error)

        let (failing, failingContinuation) = makeStream()
        failingContinuation.yield(DisplayImageUpdate(image: image(5), isFinal: false))
        failingContinuation.finish(throwing: RecordAlbumError.imageUnavailable)
        let failed = await failing.mappingImages { $0 }.collected()
        XCTAssertEqual(failed.updates.count, 1)
        XCTAssertEqual(failed.error as? RecordAlbumError, .imageUnavailable)
    }
}
