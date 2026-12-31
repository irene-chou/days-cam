import SwiftUI

/// A system font at a fixed point size that still follows the system text
/// size (#782): `size` is what it measures at the default setting, and it
/// grows or shrinks with `textStyle` from there.
private struct ScaledSystemFont: ViewModifier {
    /// The text style's scale in percent. Scaling 100 instead of `size`
    /// itself keeps the default setting exact: `@ScaledMetric` rounds its
    /// value to whole pixels, which turns 12.5pt into 12.67pt on a 3x screen.
    @ScaledMetric private var percent: CGFloat
    private let size: CGFloat
    private let weight: Font.Weight
    private let monospacedDigit: Bool

    init(size: CGFloat, weight: Font.Weight, textStyle: Font.TextStyle, monospacedDigit: Bool) {
        _percent = ScaledMetric(wrappedValue: 100, relativeTo: textStyle)
        self.size = size
        self.weight = weight
        self.monospacedDigit = monospacedDigit
    }

    func body(content: Content) -> some View {
        let font = Font.system(size: size * percent / 100, weight: weight)
        return content.font(monospacedDigit ? font.monospacedDigit() : font)
    }
}

extension View {
    /// `.font(.system(size:weight:))` that scales with Dynamic Type.
    ///
    /// - Parameters:
    ///   - size: the point size at the default text size.
    ///   - weight: the font weight.
    ///   - textStyle: the text style whose scaling curve it follows.
    ///   - monospacedDigit: use tabular digits.
    func scaledSystemFont(size: CGFloat,
                          weight: Font.Weight = .regular,
                          relativeTo textStyle: Font.TextStyle = .body,
                          monospacedDigit: Bool = false) -> some View {
        modifier(ScaledSystemFont(size: size, weight: weight, textStyle: textStyle,
                                  monospacedDigit: monospacedDigit))
    }
}
