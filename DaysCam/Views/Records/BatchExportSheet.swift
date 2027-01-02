import SwiftUI

/// The export sheet (PRD 2.0 FR-22.5–22.9, D8 「批次匯出」), for the wall's
/// batch and the viewer's one photo (#679): the preview, then 匯出中 with
/// 停止, then the failures if any.
/// Only the preview can be swiped away (that is 取消); the other two stay
/// until their buttons are used.
struct BatchExportSheet: View {
    @ObservedObject var model: BatchExportModel
    /// The 文字樣式 page for a photo (FR-19), opened from 調整文字樣式.
    let makeExportModel: (RecordPhoto) -> ExportModel

    @State private var stylingPhoto: RecordPhoto?
    @StateObject private var previewLoader = DisplayImageLoader()
    @Environment(\.displayScale) private var displayScale

    /// The carousel's share of the sheet width (D8 `.car{width:62%}`).
    static let carouselWidthRatio: CGFloat = 0.62

    /// The preview's share of the tallest the sheet can be.
    static let previewDetent: CGFloat = 0.85

    /// The preview's sheet is not shorter than this where the screen has the
    /// room: an iPhone SE's 85% is 541pt, which leaves the photo 135pt beside
    /// the two-line note, the skip line and ‹ i／M › (#820).
    static let previewMinHeight: CGFloat = 580

    /// `previewDetent` of the tallest sheet, or `previewMinHeight` if that is more.
    private struct PreviewDetent: CustomPresentationDetent {
        static func height(in context: Context) -> CGFloat? {
            max(context.maxDetentValue * BatchExportSheet.previewDetent,
                min(context.maxDetentValue, BatchExportSheet.previewMinHeight))
        }
    }

    /// The carousel's photo at its largest: 62% of the content width at 3:4.
    static var carouselMaxSize: CGSize {
        let width = ((UIScreen.main.bounds.width - 40) * carouselWidthRatio).rounded()
        return CGSize(width: width, height: (width * 4 / 3).rounded())
    }

    /// The carousel's photo is not drawn shorter than this: the marking
    /// would be too small to read (#820).
    static let carouselMinHeight: CGFloat = 160

    /// The height the layout gave the carousel's photo, 0 before the first layout.
    @State private var carouselHeight: CGFloat = 0

    var body: some View {
        // The sheet's own size whatever the content asks for, so content that
        // does not fit shows as outside `batchExportSheet` (#820).
        Color.clear
            .overlay(alignment: .top) {
                content
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 12)
            }
            .background(CameraTheme.background.ignoresSafeArea())
            .presentationDetents(detents)
            .presentationDragIndicator(model.phase == .preview ? .visible : .hidden)
            .interactiveDismissDisabled(model.phase != .preview)
            .preferredColorScheme(.light)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("batchExportSheet")
            .fullScreenCover(item: $stylingPhoto) { photo in
                ExportView(model: makeExportModel(photo))
            }
    }

    private var detents: Set<PresentationDetent> {
        model.phase == .preview ? [.custom(PreviewDetent.self)] : [.height(250)]
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .preview: preview
        case .running: progress
        case .failed: failures
        }
    }

    // MARK: - Preview (FR-22.5, FR-22.6)

    /// Everything but the carousel's photo keeps its own height; the photo
    /// takes the room that is left, up to `carouselMaxSize`, so the whole
    /// preview fits the sheet on an iPhone SE too (#820).
    private var preview: some View {
        VStack(spacing: 12) {
            VStack(spacing: 6) {
                Text(model.previewTitle)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(CameraTheme.ink)
                    .accessibilityIdentifier("batchExportTitle")
                Text(model.previewNote)
                    .font(.system(size: 13.5))
                    .foregroundColor(CameraTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let skipped = model.skippedMessage {
                    Text(skipped)
                        .font(.system(size: 13.5))
                        .foregroundColor(CameraTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("batchExportSkipped")
                }
            }
            .multilineTextAlignment(.center)
            carousel
            textOptions
            // Takes what is left only after the carousel has had its share.
            Spacer(minLength: 0).layoutPriority(-1)
            primaryButton(model.exportButtonTitle, identifier: "batchExportStartButton") { model.start() }
            secondaryButton("取消", identifier: "batchExportCancelButton") { model.cancel() }
        }
    }

    /// The photo on show with its own marking, and ‹ i／M › under it. While
    /// it loads: a low-resolution stand-in if there is one, else a spinner
    /// after 0.3 seconds; 無法載入照片 when it cannot load (#810). 匯出 stays
    /// pressable throughout: the export reads the originals itself.
    private var carousel: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.08))
                if let previewImage = previewLoader.image {
                    Image(uiImage: previewImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: Color.black.opacity(0.15), radius: 8, x: 0, y: 6)
                }
            }
            .frame(maxWidth: Self.carouselMaxSize.width,
                   minHeight: Self.carouselMinHeight, maxHeight: Self.carouselMaxSize.height)
            .aspectRatio(3 / 4, contentMode: .fit)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { carouselHeight = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.previewPhoto.flatMap(model.overlayText(for:)) ?? "")
            .accessibilityIdentifier("batchExportPreview")
            // Outside the preview's own element, so its status is found.
            .overlay {
                ImageLoadStatusView(loader: previewLoader, color: CameraTheme.inkSecondary,
                                    identifierPrefix: "batchExportPreview")
            }
            if model.exportable.count > 1 {
                HStack(spacing: 14) {
                    navButton("chevron.left", label: "上一張", identifier: "batchExportPrevious") { model.showPrevious() }
                    Text(model.previewPosition)
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundColor(CameraTheme.inkSecondary)
                        .accessibilityIdentifier("batchExportPosition")
                    navButton("chevron.right", label: "下一張", identifier: "batchExportNext") { model.showNext() }
                }
            }
        }
        // Redrawn for another photo, when 文字樣式 changed the record, or on 隱藏文字.
        .task(id: PreviewKey(photoID: model.previewPhoto?.id, profile: model.profile,
                             hidesText: model.hidesText, scale: displayScale,
                             height: carouselHeight)) {
            // Read at the size it is drawn, once the layout has said what that is.
            guard let photo = model.previewPhoto, carouselHeight > 0 else { return }
            let side = carouselHeight * displayScale
            await previewLoader.load(subject: photo.id,
                                     updates: model.previewImageUpdates(for: photo,
                                                                        targetSize: CGSize(width: side, height: side)))
        }
    }

    private struct PreviewKey: Equatable {
        let photoID: String?
        let profile: CameraProfile?
        let hidesText: Bool
        let scale: CGFloat
        let height: CGFloat
    }

    private var textOptions: some View {
        ExportTextOptions(hidesText: model.hidesText, recordHidesText: model.recordHidesText,
                          hidesTextChoice: model.hidesTextChoice,
                          hideIdentifier: "exportHideTextButton", styleIdentifier: "batchExportStyleLink",
                          onToggle: { model.toggleHidesText() }, onStyle: { stylingPhoto = model.previewPhoto })
    }

    private func navButton(_ systemImage: String, label: String, identifier: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(CameraTheme.ink)
                .frame(width: 30, height: 30)
                .background(Circle().fill(CameraTheme.ink.opacity(0.07)))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Progress (FR-22.7)

    private var progress: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("匯出中")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(CameraTheme.ink)
                .accessibilityIdentifier("batchExportProgressTitle")
            ProgressView(value: model.progressFraction)
                .progressViewStyle(.linear)
                .tint(CameraTheme.accent)
                .accessibilityHidden(true)
            Text(model.progressText)
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundColor(CameraTheme.inkSecondary)
                .accessibilityLabel("已完成 \(model.progressText)")
                .accessibilityIdentifier("batchExportProgressText")
            Spacer(minLength: 0)
            secondaryButton("停止", identifier: "batchExportStopButton") { model.stop() }
                .disabled(model.isStopping)
                .opacity(model.isStopping ? 0.5 : 1)
        }
    }

    // MARK: - Failures (FR-22.9)

    private var failures: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.failureTitle)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(CameraTheme.ink)
                .accessibilityIdentifier("batchExportFailureTitle")
            Text(model.failureMessage)
                .font(.system(size: 13.5))
                .foregroundColor(CameraTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("batchExportFailureMessage")
            Spacer(minLength: 0)
            primaryButton("重試失敗的", identifier: "batchExportRetryButton") { model.retryFailed() }
            secondaryButton("好", identifier: "batchExportDoneButton") { model.acknowledgeFailures() }
        }
    }

    // MARK: - Buttons

    private func primaryButton(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        ExportPrimaryButton(title: title, identifier: identifier, action: action)
    }

    private func secondaryButton(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        ExportSecondaryButton(title: title, identifier: identifier, action: action)
    }
}
