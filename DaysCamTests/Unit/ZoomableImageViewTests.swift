import UIKit
import XCTest
@testable import DaysCam

/// #788 acceptance 6: the viewer's zoom rules, and the scroll view that
/// applies them.
@MainActor
final class ZoomableImageViewTests: XCTestCase {
    // MARK: Rules

    func testTheLimitsAreNamedConstants() {
        XCTAssertEqual(PhotoZoom.minimumScale, 1)
        XCTAssertEqual(PhotoZoom.maximumScale, 4)
        XCTAssertEqual(PhotoZoom.doubleTapScale, 2)
    }

    func testScaleIsHeldBetweenOneAndFour() {
        XCTAssertEqual(PhotoZoom.clamped(0.3), 1)
        XCTAssertEqual(PhotoZoom.clamped(1), 1)
        XCTAssertEqual(PhotoZoom.clamped(2.6), 2.6)
        XCTAssertEqual(PhotoZoom.clamped(4), 4)
        XCTAssertEqual(PhotoZoom.clamped(9), 4)
    }

    func testDoubleTapSwitchesBetweenOneAndTwo() {
        XCTAssertEqual(PhotoZoom.doubleTapTarget(from: 1), 2)
        XCTAssertEqual(PhotoZoom.doubleTapTarget(from: 2), 1)
        XCTAssertEqual(PhotoZoom.doubleTapTarget(from: 1.4), 1, "any zoom goes back to 1×")
        XCTAssertEqual(PhotoZoom.doubleTapTarget(from: 4), 1)
        XCTAssertEqual(PhotoZoom.doubleTapTarget(from: 1.005), 2, "a hair off 1× is still 1×")
    }

    func testVoiceOverStepsGoOneTwoFour() {
        XCTAssertEqual(PhotoZoom.stepUp(from: 1), 2)
        XCTAssertEqual(PhotoZoom.stepUp(from: 2), 4)
        XCTAssertEqual(PhotoZoom.stepUp(from: 4), 4)
        XCTAssertEqual(PhotoZoom.stepUp(from: 2.5), 4)
        XCTAssertEqual(PhotoZoom.stepDown(from: 4), 2)
        XCTAssertEqual(PhotoZoom.stepDown(from: 2), 1)
        XCTAssertEqual(PhotoZoom.stepDown(from: 1), 1)
        XCTAssertEqual(PhotoZoom.stepDown(from: 2.5), 2)
    }

    func testDetailScaleRoundsUpToAStep() {
        XCTAssertEqual(PhotoZoom.detailScale(for: 1), 1)
        XCTAssertEqual(PhotoZoom.detailScale(for: 1.005), 1)
        XCTAssertEqual(PhotoZoom.detailScale(for: 1.3), 2)
        XCTAssertEqual(PhotoZoom.detailScale(for: 2), 2)
        XCTAssertEqual(PhotoZoom.detailScale(for: 2.1), 4)
        XCTAssertEqual(PhotoZoom.detailScale(for: 4), 4)
    }

    func testFittedSizeKeepsTheShape() {
        let page = CGSize(width: 300, height: 600)
        XCTAssertEqual(PhotoZoom.fittedSize(for: CGSize(width: 3000, height: 4000), in: page),
                       CGSize(width: 300, height: 400))
        XCTAssertEqual(PhotoZoom.fittedSize(for: CGSize(width: 100, height: 400), in: page),
                       CGSize(width: 150, height: 600))
        XCTAssertEqual(PhotoZoom.fittedSize(for: .zero, in: page), .zero)
    }

    func testZoomRectIsAPageOverTheScaleAroundThePoint() {
        let rect = PhotoZoom.zoomRect(center: CGPoint(x: 100, y: 200), bounds: CGSize(width: 300, height: 600), scale: 2)
        XCTAssertEqual(rect, CGRect(x: 25, y: 50, width: 150, height: 300))
    }

    // MARK: Scroll view

    private func image(_ width: CGFloat, _ height: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func makeView(image: UIImage) -> ZoomingScrollView {
        let view = ZoomingScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        view.setImage(image)
        view.layoutIfNeeded()
        return view
    }

    func testThePhotoIsFittedAndCenteredAtOne() {
        let view = makeView(image: image(300, 400))
        XCTAssertEqual(view.minimumZoomScale, PhotoZoom.minimumScale)
        XCTAssertEqual(view.maximumZoomScale, PhotoZoom.maximumScale)
        XCTAssertEqual(view.zoomScale, 1)
        XCTAssertEqual(view.imageView.frame, CGRect(x: 0, y: 100, width: 300, height: 400))
        XCTAssertEqual(view.imageView.accessibilityIdentifier, "photoDetailImage")
        XCTAssertEqual(view.imageView.accessibilityCustomActions?.map(\.name), ["放大", "縮小"])
    }

    func testZoomingStaysWithinTheLimits() {
        let view = makeView(image: image(300, 400))
        view.zoom(to: 9, center: CGPoint(x: 150, y: 200), animated: false)
        XCTAssertEqual(view.zoomScale, 4, accuracy: 0.001)
        XCTAssertEqual(view.imageView.frame.width, 1200, accuracy: 0.5)
        view.zoom(to: 0.2, center: CGPoint(x: 150, y: 200), animated: false)
        XCTAssertEqual(view.zoomScale, 1, accuracy: 0.001)
        XCTAssertEqual(view.imageView.frame, CGRect(x: 0, y: 100, width: 300, height: 400))
    }

    func testZoomingPutsTheTappedPointInTheMiddleAndKeepsEdgesOut() {
        let view = makeView(image: image(300, 400))
        view.zoom(to: 2, center: CGPoint(x: 150, y: 200), animated: false)
        view.layoutIfNeeded()
        XCTAssertEqual(view.zoomScale, 2, accuracy: 0.001)
        XCTAssertEqual(view.contentSize.width, 600, accuracy: 0.5)
        XCTAssertEqual(view.contentOffset.x, 150, accuracy: 0.5, "the middle of the photo is centered")
        // A corner tap cannot pull the photo's edge inside the page.
        view.zoom(to: 1, center: .zero, animated: false)
        view.zoom(to: 2, center: .zero, animated: false)
        XCTAssertEqual(view.contentOffset.x, 0, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(view.contentOffset.y, 0)
    }

    func testASharperImageOfTheSameShapeKeepsTheZoom() {
        let view = makeView(image: image(300, 400))
        view.zoom(to: 2, center: CGPoint(x: 200, y: 300), animated: false)
        let offset = view.contentOffset
        let frame = view.imageView.frame
        view.setImage(image(600, 800))
        view.layoutIfNeeded()
        XCTAssertEqual(view.zoomScale, 2, accuracy: 0.001)
        XCTAssertEqual(view.contentOffset, offset, "the photo does not jump")
        XCTAssertEqual(view.imageView.frame, frame)
    }

    func testAnotherShapeStartsOverAtOne() {
        let view = makeView(image: image(300, 400))
        view.zoom(to: 2, center: CGPoint(x: 150, y: 200), animated: false)
        view.setImage(image(400, 300))
        view.layoutIfNeeded()
        XCTAssertEqual(view.zoomScale, 1, accuracy: 0.001)
        XCTAssertEqual(view.imageView.frame, CGRect(x: 0, y: 187.5, width: 300, height: 225))
    }

    func testThePagerIsHeldOnlyWhileZoomed() {
        let pager = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        let container = UIView(frame: pager.bounds)
        pager.addSubview(container)
        let view = makeView(image: image(300, 400))
        container.addSubview(view)
        XCTAssertTrue(pager.isScrollEnabled)
        view.zoom(to: 2, center: CGPoint(x: 150, y: 200), animated: false)
        XCTAssertFalse(pager.isScrollEnabled, "a zoomed photo is dragged, not paged")
        view.resetZoom(animated: false)
        XCTAssertTrue(pager.isScrollEnabled)
        XCTAssertEqual(view.zoomScale, 1, accuracy: 0.001)
    }

    func testZoomSettlingReportsTheScaleAndSpeaksIt() {
        let view = makeView(image: image(300, 400))
        // The first layout reports 1× too; let it pass.
        drainMainQueue()
        var reported: [CGFloat] = []
        view.onZoomSettled = { reported.append($0) }
        view.zoom(to: 2, center: CGPoint(x: 150, y: 200), animated: false)
        XCTAssertEqual(view.imageView.accessibilityValue, "2 倍")
        view.resetZoom(animated: false)
        XCTAssertNil(view.imageView.accessibilityValue)
        drainMainQueue()
        XCTAssertEqual(reported, [2, 1])
    }

    /// #810: while the page shows the low-resolution stand-in the image's
    /// value says so, next to the scale when zoomed; the final image at 1×
    /// has no value.
    func testTheStandInIsNamedInTheImagesValue() {
        let view = makeView(image: image(30, 40))
        XCTAssertNil(view.imageView.accessibilityValue)
        view.isLowResolution = true
        XCTAssertEqual(view.imageView.accessibilityValue, "低解析度預覽")
        view.zoom(to: 2, center: CGPoint(x: 150, y: 200), animated: false)
        XCTAssertEqual(view.imageView.accessibilityValue, "2 倍，低解析度預覽")
        view.setImage(image(300, 400))
        view.isLowResolution = false
        XCTAssertEqual(view.imageView.accessibilityValue, "2 倍", "the final image keeps the zoom")
        XCTAssertEqual(view.zoomScale, 2, accuracy: 0.001)
        view.resetZoom(animated: false)
        XCTAssertNil(view.imageView.accessibilityValue)
    }

    private func drainMainQueue() {
        let done = expectation(description: "main queue drained")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }
}
