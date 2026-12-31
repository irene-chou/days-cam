import SwiftUI
import UIKit
import XCTest
@testable import DaysCam

/// #777: text colors reach WCAG 1.4.3's 4.5:1 on the surfaces they sit on.
final class CameraThemeTests: XCTestCase {
    private struct RGBA {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
    }

    private func rgba(_ color: Color) -> RGBA {
        var value = RGBA()
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        XCTAssertTrue(resolved.getRed(&value.red, green: &value.green, blue: &value.blue, alpha: &value.alpha))
        return value
    }

    /// `foreground` drawn over an opaque `background`.
    private func blended(_ foreground: RGBA, over background: RGBA) -> RGBA {
        let alpha = foreground.alpha
        return RGBA(red: foreground.red * alpha + background.red * (1 - alpha),
                    green: foreground.green * alpha + background.green * (1 - alpha),
                    blue: foreground.blue * alpha + background.blue * (1 - alpha),
                    alpha: 1)
    }

    private func luminance(_ color: RGBA) -> CGFloat {
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.red) + 0.7152 * channel(color.green) + 0.0722 * channel(color.blue)
    }

    /// The WCAG contrast ratio of `color` as text on `surface`.
    private func contrast(_ color: Color, on surface: RGBA) -> CGFloat {
        let text = luminance(blended(rgba(color), over: surface))
        let ground = luminance(surface)
        return (max(text, ground) + 0.05) / (min(text, ground) + 0.05)
    }

    private var background: RGBA { rgba(CameraTheme.background) }
    private var white: RGBA { RGBA(red: 1, green: 1, blue: 1, alpha: 1) }
    /// `fill` is `ink` at 7%: what it looks like on the background.
    private var fillOnBackground: RGBA { blended(rgba(CameraTheme.fill), over: background) }

    /// 1: the values the card names.
    func testTokenValues() {
        XCTAssertEqual(rgba(CameraTheme.inkSecondary).alpha, 0.68, accuracy: 0.005)
        let activeText = rgba(CameraTheme.activeText)
        XCTAssertEqual(activeText.red, 0xA8 / 255, accuracy: 1 / 255)
        XCTAssertEqual(activeText.green, 0x5C / 255, accuracy: 1 / 255)
        XCTAssertEqual(activeText.blue, 0x18 / 255, accuracy: 1 / 255)
        let destructive = rgba(SelectionActionButton.destructive)
        XCTAssertEqual(destructive.red, 0xC8 / 255, accuracy: 1 / 255)
        XCTAssertEqual(destructive.green, 0x3A / 255, accuracy: 1 / 255)
        XCTAssertEqual(destructive.blue, 0x25 / 255, accuracy: 1 / 255)
    }

    /// 2: each text color is at least 4.5:1 where it is used.
    func testTextColorsReachContrastOnTheirSurfaces() {
        XCTAssertGreaterThanOrEqual(contrast(CameraTheme.inkSecondary, on: background), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(CameraTheme.inkSecondary, on: white), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(CameraTheme.inkSecondary, on: fillOnBackground), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(CameraTheme.activeText, on: background), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(SelectionActionButton.destructive, on: background), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(CameraTheme.inkOnAccent, on: rgba(CameraTheme.accent)), 4.5)
    }
}
