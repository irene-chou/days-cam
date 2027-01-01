import SwiftUI
import XCTest
@testable import DaysCam

/// #827: the wall knows when it is not on its newest row. The numbers are
/// scroll geometries logged on an iPhone 17 simulator with 60 photos.
final class PhotoWallViewTests: XCTestCase {
    private func below(content: CGFloat, offset: CGFloat, container: CGFloat, top: CGFloat) -> CGFloat {
        PhotoWallView.heightBelowViewport(contentHeight: content, offset: offset, containerHeight: container,
                                          insets: EdgeInsets(top: top, leading: 0, bottom: 0, trailing: 0))
    }

    func testNothingIsBelowAWallOnItsNewestRow() {
        XCTAssertEqual(below(content: 804, offset: 66, container: 738, top: 0), 0)
        XCTAssertEqual(below(content: 3015, offset: 2361, container: 588, top: 66), 0)
        XCTAssertEqual(below(content: 3015, offset: 2245, container: 588, top: 182), 0)
    }

    func testTheRestIsBelowAWallLeftOnItsOldestRow() {
        XCTAssertEqual(below(content: 3163, offset: 0, container: 588, top: 66), 2509)
        XCTAssertEqual(below(content: 3541, offset: -116, container: 588, top: 182), 2887)
    }

    func testAWallShorterThanTheScreenHasNothingBelow() {
        XCTAssertLessThanOrEqual(below(content: 300, offset: -182, container: 588, top: 182), 0)
    }
}
