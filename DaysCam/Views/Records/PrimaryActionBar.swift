import SwiftUI

/// A bottom bar built around one wide primary action (#774): the wall's
/// 加入照片｜拍照 (PRD 2.0 FR-17.6) and the viewer's 匯出｜刪除
/// (FR-18.5). The `PrimaryCapsuleButton` takes the width the
/// `BarIconButton`s beside it leave.
struct PrimaryActionBar<Content: View>: View {
    /// The gap between the bar's buttons.
    static var spacing: CGFloat { 12 }

    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: Self.spacing) { content }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 8)
    }
}

/// The primary action of a `PrimaryActionBar`: a 52pt capsule as wide as the
/// bar allows, `accent` under `inkOnAccent`, dimmed while pressed or disabled.
struct PrimaryCapsuleButton: View {
    /// The capsule's height.
    static let height: CGFloat = 52

    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 19, weight: .semibold))
                Text(title)
                    .font(.system(size: 17, weight: .heavy))
                    .lineLimit(1)
            }
            .foregroundColor(CameraTheme.inkOnAccent)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .background(Capsule().fill(CameraTheme.accent))
            .contentShape(Capsule())
        }
        .buttonStyle(PrimaryActionStyle())
    }
}

/// A secondary action of a `PrimaryActionBar`: a 22pt symbol in a 44pt
/// square with no title, so `label` is what VoiceOver reads.
struct BarIconButton: View {
    /// The side of the square tap area.
    static let side: CGFloat = 44

    let systemImage: String
    let label: String
    let color: Color
    /// A spinner takes the symbol's place: the action is running (#805); the
    /// caller disables the button.
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 22))
                .foregroundColor(color)
                .opacity(isBusy ? 0 : 1)
                .overlay {
                    if isBusy {
                        ProgressView()
                            .tint(color)
                            .accessibilityIdentifier("barIconBusy")
                    }
                }
                .frame(width: Self.side, height: Self.side)
                .contentShape(Rectangle())
        }
        .buttonStyle(PrimaryActionStyle())
        .accessibilityLabel(label)
    }
}

/// Dims a `PrimaryActionBar` button while pressed or disabled, as the
/// selection bar's actions do.
private struct PrimaryActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.5 : 1) : 0.35)
    }
}
