import SwiftUI

/// The photo viewer of one record (PRD 2.0 FR-18, D-7 screen 3).
///
/// Each photo is shown at its own aspect ratio, the plain original unless
/// 疊字 is on (`PhotoDetailModel.pageImage`, #699, #738); swiping moves
/// through the wall's order. 文字樣式 sits at the top right; the bottom bar
/// (#774) holds the wide 匯出 that opens the export sheet the batch export
/// uses, with just this photo, and 刪除 that asks remove-or-delete (FR-18.6).
struct PhotoDetailView: View {
    @StateObject private var model: PhotoDetailModel
    @Environment(\.dismiss) private var dismiss
    /// The photo whose 文字樣式 page is up; only `-UITestOpenExport` opens it
    /// from here, otherwise it is reached from the export sheet.
    @State private var stylingPhoto: RecordPhoto?
    /// The remove-or-delete dialog is up.
    @State private var showsRemoveOrDelete = false
    /// Builds the 文字樣式 page's model for a photo of this record.
    private let makeExportModel: (RecordPhoto) -> ExportModel

    init(model: PhotoDetailModel, makeExportModel: @escaping (RecordPhoto) -> ExportModel) {
        _model = StateObject(wrappedValue: model)
        self.makeExportModel = makeExportModel
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $model.selectedID) {
                ForEach(model.photos) { photo in
                    PhotoDetailPage(model: model, photo: photo)
                        .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            actionBar
        }
        .background(CameraTheme.background.ignoresSafeArea())
        .overlay(alignment: .bottom) { toastOverlay }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("photoDetail")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { titleView }
            ToolbarItem(placement: .topBarTrailing) { styleButton }
        }
        .tint(CameraTheme.active)
        .onAppear {
            model.reload()
            model.startObservingLibrary()
            openExportIfRequested()
        }
        .onDisappear { model.stopObservingLibrary() }
        .fullScreenCover(item: $stylingPhoto) { photo in
            ExportView(model: makeExportModel(photo))
        }
        // Progress and failures stay on the sheet, which cannot be swiped
        // away then, so the viewer cannot be used until it ends.
        .sheet(item: exportBinding) { export in
            BatchExportSheet(model: export, makeExportModel: makeExportModel)
        }
        .onChange(of: model.shouldDismiss) { _, shouldDismiss in
            if shouldDismiss { dismiss() }
        }
        .alert("無法完成", isPresented: errorBinding) {
            Button("好") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: - Header (FR-18.1)

    private var titleView: some View {
        VStack(spacing: 1) {
            if let photo = model.currentPhoto {
                Text(model.title(for: photo))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(CameraTheme.ink)
                    .lineLimit(1)
                if let line = model.dateLine(for: photo) {
                    Text(line)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundColor(CameraTheme.inkSecondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("photoDetailTitle")
    }

    /// 文字樣式 at the top right (#774): opens the record's style page, and is
    /// pressable for a photo without a date too.
    private var styleButton: some View {
        Button {
            stylingPhoto = model.currentPhoto
        } label: {
            Image(systemName: "text.below.photo")
        }
        .disabled(model.currentPhoto == nil)
        .accessibilityLabel("文字樣式")
        .accessibilityIdentifier("photoDetailStyleButton")
    }

    // MARK: - Bottom bar (#679)

    /// 匯出｜刪除: 匯出 is the wide primary capsule, 刪除 an icon key at its
    /// right (#774). 匯出 is off for a photo without a date (§6.1.3); 刪除
    /// asks remove-or-delete, its popover pointing at it.
    private var actionBar: some View {
        PrimaryActionBar {
            PrimaryCapsuleButton(title: "匯出", systemImage: "square.and.arrow.up") {
                model.beginExport()
            }
            .disabled(!model.canStartExport)
            .accessibilityIdentifier("photoDetailExportButton")
            // A spinner while the photo is being removed or deleted (#805).
            BarIconButton(systemImage: "trash", label: "刪除", color: SelectionActionButton.destructive,
                          isBusy: model.isRemoving) {
                showsRemoveOrDelete = true
            }
            .disabled(!model.canRemove)
            .accessibilityIdentifier("photoDetailDeleteButton")
            .removeOrDeleteDialog(isPresented: $showsRemoveOrDelete,
                                  title: RemoveOrDeleteDialog.title(recordName: model.recordName),
                                  recordName: model.recordName,
                                  onRemove: { Task { await model.removeFromRecord() } },
                                  onDelete: { Task { await model.deletePhoto() } })
        }
        .overlay(alignment: .top) {
            Rectangle().fill(CameraTheme.ink.opacity(0.08)).frame(height: 1)
        }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let toastState = model.toastState {
            ToastView(state: toastState)
                .padding(.bottom, 90)
                .transition(.opacity)
                .animation(.easeInOut, value: toastState.id)
                .accessibilityIdentifier("exportToast")
        }
    }

    /// Swiping the preview away is 取消.
    private var exportBinding: Binding<BatchExportModel?> {
        Binding(get: { model.export }, set: { if $0 == nil { model.export?.cancel() } })
    }

    /// Debug UI tests: `-UITestOpenExport` opens the 文字樣式 page of the photo
    /// on screen once per launch (#620).
    private func openExportIfRequested() {
        #if DEBUG
        guard UITestExportLaunch.consumeExport(), let photo = model.currentPhoto else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { stylingPhoto = photo }
        #endif
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }
}

/// One page: the photo, marked with the record's overlay (FR-18.2, #745),
/// which can be pinched, double-tapped and dragged (#788). While the photo
/// loads the page shows a low-resolution stand-in if there is one, else a
/// spinner after 0.3 seconds; 無法載入照片 when it cannot load (#810).
private struct PhotoDetailPage: View {
    @ObservedObject var model: PhotoDetailModel
    let photo: RecordPhoto

    @StateObject private var loader = DisplayImageLoader()
    /// How many times the page's pixels the image is loaded at: more than 1
    /// once a zoom has settled, so the enlarged photo stays sharp.
    @State private var detailScale = PhotoZoom.minimumScale
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the image depends on; a change reloads it.
    private struct Key: Equatable {
        let photoID: String
        let profile: CameraProfile?
        let size: CGSize
        let detailScale: CGFloat
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image = loader.image {
                    // The whole marked image zooms, its overlay with it.
                    ZoomableImageView(image: image,
                                      isFinal: loader.isFinal,
                                      isCurrent: model.selectedID == photo.id,
                                      reducesMotion: reduceMotion) { scale in
                        detailScale = PhotoZoom.detailScale(for: scale)
                    }
                }
                // On the page's own background, so the ink tokens (#810).
                ImageLoadStatusView(loader: loader, color: CameraTheme.inkSecondary, identifierPrefix: "photoDetail")
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .task(id: Key(photoID: photo.id, profile: model.profile, size: proxy.size, detailScale: detailScale)) {
                // The library gives at most the original's own pixels.
                let pixels = CGSize(width: proxy.size.width * displayScale * detailScale,
                                    height: proxy.size.height * displayScale * detailScale)
                guard pixels.width > 0, pixels.height > 0 else { return }
                await loader.load(subject: photo.id, updates: model.pageImageUpdates(for: photo, targetSize: pixels))
            }
        }
    }
}
