import SwiftUI

/// The downward drag that closes a photo's 文字樣式 page (#802): from the
/// blank space around the preview or from the sheet's title row. The page
/// does not follow the finger; it closes when the drag ends.
enum StylePageDismissDrag {
    /// How far down (pt) a drag has to end for the page to close: more than
    /// the title row's 44pt, so a touch that slips does not count.
    static let minimumDownwardTravel: CGFloat = 60

    /// Whether a drag that ended with `translation` closes the page: down by
    /// at least `minimumDownwardTravel` and more vertical than horizontal.
    static func closes(translation: CGSize) -> Bool {
        translation.height >= minimumDownwardTravel && translation.height > abs(translation.width)
    }

    /// A touch that ends within this far (pt) of where it began is a tap.
    static let tapSlop: CGFloat = 10

    /// Whether a touch that ended with `translation` was a tap.
    static func isTap(translation: CGSize) -> Bool {
        abs(translation.width) < tapSlop && abs(translation.height) < tapSlop
    }

    /// The gesture itself; `onClose` runs once, when a closing drag ends.
    static func gesture(onClose: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: tapSlop).onEnded { value in
            if closes(translation: value.translation) {
                onClose()
            }
        }
    }

    /// The blank space's gesture: a tap closes too. One gesture decides both
    /// when the touch ends, so a short drag is neither (a tap gesture beside
    /// the drag still fired after 40pt of travel).
    static func tapOrDragGesture(onClose: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0).onEnded { value in
            if isTap(translation: value.translation) || closes(translation: value.translation) {
                onClose()
            }
        }
    }
}

/// The 文字樣式 sheet from the bottom (#718 option A): its title row (‹ on a
/// layer's page; no key of its own to close, the host's 收起 does that,
/// #787; a drag down on the row asks the host to close, #802), the layer
/// panel flat on the sheet's one surface, and on the layer list a line
/// saying where changes are saved. A photo's style page shows it; the host
/// sizes and places it.
struct StylePanelSheet<Host: OverlayPanelHosting>: View {
    @ObservedObject private var model: Host
    @ObservedObject private var panelModel: OverlayPanelModel
    private let contentHeight: CGFloat
    private let tabBarHeight: CGFloat
    private let note: String
    private let onDismissDrag: () -> Void

    /// `contentHeight` is the panel's on the layer list; a layer's page also
    /// takes the note's row. `note` says where changes are saved.
    /// `onDismissDrag` runs when a drag down on the title row ends past
    /// `StylePageDismissDrag.minimumDownwardTravel`.
    init(model: Host, contentHeight: CGFloat, tabBarHeight: CGFloat, note: String,
         onDismissDrag: @escaping () -> Void) {
        _model = ObservedObject(wrappedValue: model)
        _panelModel = ObservedObject(wrappedValue: model.panelModel)
        self.contentHeight = contentHeight
        self.tabBarHeight = tabBarHeight
        self.note = note
        self.onDismissDrag = onDismissDrag
    }

    /// The sheet's rows other than the panel's content: the title row, the
    /// panel's top padding and segmented row, and the note.
    static func chromeHeight(tabBarHeight: CGFloat) -> CGFloat {
        CameraScreenLayoutMetrics.styleSheetHeaderHeight + CameraScreenLayoutMetrics.panelTopPadding
            + tabBarHeight + CameraScreenLayoutMetrics.styleSheetNoteHeight
    }

    var body: some View {
        let chrome = CameraScreenLayoutMetrics.panelTopPadding + tabBarHeight
        // The note is the layer list's foot only; a layer's page takes its
        // room (#718 option A ②③).
        let showsNote = panelModel.route == .root
        let panelContentHeight = contentHeight + (showsNote ? 0 : CameraScreenLayoutMetrics.styleSheetNoteHeight)
        VStack(spacing: 0) {
            header
                .background(CameraTheme.background)
                .zIndex(1)
            OverlayPanelView(model: model,
                             contentHeight: panelContentHeight,
                             tabBarHeight: tabBarHeight,
                             bottomSafeAreaInset: 0,
                             showsCollapseButton: false,
                             drawsSurface: false)
                .frame(height: panelContentHeight + chrome)
            if showsNote {
                noteRow
            }
            Spacer(minLength: 0)
        }
        .background(surface.ignoresSafeArea(edges: .bottom))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stylePanel")
    }

    private var header: some View {
        ZStack {
            Text(panelModel.route.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(CameraTheme.ink)
                .lineLimit(1)
                .padding(.horizontal, PanelBackButton.reservedWidth)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("stylePanelTitle")
            HStack {
                // A pushed layer page goes back to the layer list (#718).
                if panelModel.route != .root {
                    PanelBackButton { panelModel.goBack() }
                }
                Spacer()
            }
            .padding(.horizontal, 8)
        }
        .frame(height: CameraScreenLayoutMetrics.styleSheetHeaderHeight)
        // The whole row, title included, takes the drag down that closes the
        // page (#802); the back key keeps its tap.
        .contentShape(Rectangle())
        .gesture(StylePageDismissDrag.gesture(onClose: onDismissDrag))
    }

    private var noteRow: some View {
        Text(note)
            .font(.system(size: 11.5))
            .foregroundColor(CameraTheme.inkSecondary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: CameraScreenLayoutMetrics.styleSheetNoteHeight)
            .accessibilityIdentifier("stylePanelNote")
    }

    /// The camera background, top corners rounded, a soft shadow along the
    /// top edge.
    private var surface: some View {
        let radius = CameraScreenLayoutMetrics.panelTopCornerRadius
        return UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: 0,
                                      bottomTrailingRadius: 0, topTrailingRadius: radius, style: .continuous)
            .fill(CameraTheme.background)
            .shadow(color: CameraTheme.popoverShadow, radius: CameraScreenLayoutMetrics.panelShadowRadius,
                    x: 0, y: CameraScreenLayoutMetrics.panelShadowYOffset)
    }
}
