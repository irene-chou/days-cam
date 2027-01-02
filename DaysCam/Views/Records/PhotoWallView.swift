import SwiftUI

/// The photo wall of one record (PRD 2.0 FR-17, D-7 screen 2).
///
/// The record's photos by month, oldest to newest, opened at the newest, each
/// square marked with its day count. The bottom bar adds photos from the
/// library or opens the camera; in selection mode it exports or removes the
/// ticked photos (FR-17.11–17.15).
struct PhotoWallView: View {
    @StateObject private var model: PhotoWallModel
    @ObservedObject var listModel: RecordListModel
    let styleCenter: StyleEditingCenter
    let makeCameraModel: @MainActor (UUID) -> CameraScreenModel
    @State private var viewerPhotoID: String?
    @Environment(\.scenePhase) private var scenePhase
    /// The open camera, built when it opens and dropped when it closes
    /// (#621).
    @State private var camera: CameraSession?
    /// The record the camera's switcher had selected when it closed.
    @State private var cameraReturnRecordID: UUID?
    @State private var showsPicker = false
    /// The remove-or-delete dialog is up (FR-17.14).
    @State private var showsRemoveOrDelete = false
    /// Cell frames and the finger for slide selection; not view state.
    @State private var slide = WallSlideTracker()
    /// A slide selection holds the finger; the wall stops scrolling under it.
    @State private var isSliding = false
    /// Height the comparison card takes from the top of the wall (#793).
    @State private var comparisonInset: CGFloat = 0
    /// The wall keeps to the newest photo until something scrolls it (#827).
    @State private var staysOnNewest = true

    static let columnSpacing: CGFloat = 2
    static let columnCount = 3

    init(profileID: UUID,
         listModel: RecordListModel,
         styleCenter: StyleEditingCenter,
         makeCameraModel: @escaping @MainActor (UUID) -> CameraScreenModel) {
        _model = StateObject(wrappedValue: listModel.photoWallModel(for: profileID, resolveFont: { [styleCenter] style in
            OverlayMetrics.resolvedFont(for: style, availability: styleCenter.fontLibrary)
        }))
        self.listModel = listModel
        self.styleCenter = styleCenter
        self.makeCameraModel = makeCameraModel
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.showsLimitedNotice && showsBottomBar { limitedBanner }
            if model.showsAlbumSyncNotice && model.content == .photos { albumSyncNotice }
            content
            if model.isSelecting {
                selectionBar
            } else if showsBottomBar {
                bottomBar
            }
        }
        .background(CameraTheme.background.ignoresSafeArea())
        .overlay(alignment: .bottom) { toastOverlay }
        .navigationBarTitleDisplayMode(.inline)
        // 全選 takes the back button's place while selecting (FR-17.11).
        .navigationBarBackButtonHidden(model.isSelecting)
        .toolbar {
            if model.isSelecting {
                ToolbarItem(placement: .topBarLeading) { selectAllButton }
                ToolbarItem(placement: .principal) { selectionTitleView }
                ToolbarItem(placement: .topBarTrailing) { cancelSelectionButton }
            } else if model.content == .permissionIntro {
                // The intro has only back and the title (§7.1).
                ToolbarItem(placement: .principal) { titleView }
            } else {
                ToolbarItem(placement: .principal) { titleView }
                ToolbarItem(placement: .topBarTrailing) { selectButton }
                if #available(iOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) { moreMenu }
            }
        }
        .tint(CameraTheme.active)
        .task { await model.prepare() }
        .onAppear {
            model.reload()
            model.startObservingLibrary()
            openNewestIfRequested()
        }
        .onDisappear { model.stopObservingLibrary() }
        // Back from Settings the status may have changed (§7.4).
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.reload() }
        }
        .sheet(isPresented: $showsPicker) {
            PhotoPicker { ids in
                showsPicker = false
                Task { await model.addPhotos(ids: ids) }
            }
            .ignoresSafeArea()
        }
        // Closing the camera returns to the record its switcher has
        // selected (FR-20.11): another record's wall replaces this one;
        // otherwise this wall re-reads the record for new photos and a newly
        // bound album (FR-20.4).
        .fullScreenCover(item: $camera, onDismiss: cameraDidClose) { session in
            CameraScreen(model: session.model) {
                cameraReturnRecordID = session.model.selectedProfileID
                camera = nil
            }
        }
        .navigationDestination(item: $viewerPhotoID) { photoID in
            PhotoDetailView(model: listModel.photoDetailModel(
                for: model.profileID, startingAt: photoID,
                resolveFont: { [styleCenter] style in
                    OverlayMetrics.resolvedFont(for: style, availability: styleCenter.fontLibrary)
                }),
                makeExportModel: { [listModel, styleCenter, profileID = model.profileID] photo in
                    listModel.exportModel(for: profileID, photo: photo, styleCenter: styleCenter)
                })
        }
        .sheet(item: batchExportBinding) { batch in
            BatchExportSheet(model: batch) { [listModel, styleCenter, profileID = model.profileID] photo in
                listModel.exportModel(for: profileID, photo: photo, styleCenter: styleCenter)
            }
        }
        .sheet(item: comparisonBinding) { sheet in
            ComparisonSheet(model: sheet, library: listModel.library) { [listModel, styleCenter, profileID = model.profileID] photo in
                listModel.exportModel(for: profileID, photo: photo, styleCenter: styleCenter)
            }
        }
        .onChange(of: model.photoIDs) { _, _ in openNewestIfRequested() }
        .alert(model.errorTitle, isPresented: errorBinding) {
            Button("好") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: - Header

    private var titleView: some View {
        VStack(spacing: 1) {
            Text(model.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(CameraTheme.ink)
                .lineLimit(1)
            Text(model.subtitle)
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundColor(CameraTheme.inkSecondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("wallTitle")
    }

    // The whole top bar (選取, ⋯, 全選, 取消) uses the default text color,
    // not the theme's (2026-11-01 ruling, #662).

    /// 選取, left of ⋯; off for an empty record (FR-17.9, FR-17.10).
    private var selectButton: some View {
        Button("選取") { model.beginSelecting() }
            .font(.system(size: 14, weight: .semibold))
            .tint(.primary)
            .disabled(!model.canSelect)
            .accessibilityIdentifier("wallSelectButton")
    }

    private var selectAllButton: some View {
        Button(model.isAllSelected ? "取消全選" : "全選") {
            if model.isAllSelected { model.deselectAll() } else { model.selectAll() }
        }
        .font(.system(size: 14, weight: .semibold))
        .tint(.primary)
        .accessibilityIdentifier("wallSelectAllButton")
    }

    /// "已選 N 張" (or "選取照片") over the record's name.
    private var selectionTitleView: some View {
        VStack(spacing: 1) {
            Text(model.selectionTitle)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundColor(CameraTheme.ink)
                .lineLimit(1)
            Text(model.title)
                .font(.system(size: 11.5))
                .foregroundColor(CameraTheme.inkSecondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("wallTitle")
    }

    private var cancelSelectionButton: some View {
        Button("取消") { model.endSelecting() }
            .font(.system(size: 14, weight: .semibold))
            .tint(.primary)
            .accessibilityIdentifier("wallCancelSelectionButton")
    }

    /// 日期設定 / 刪除相簿 and nothing else (FR-17.9).
    private var moreMenu: some View {
        Menu {
            Button {
                listModel.editFromWall(id: model.profileID)
            } label: {
                Label("日期設定", systemImage: "calendar")
            }
            if model.isLimited {
                Button {
                    model.openLimitedAccessSettings()
                } label: {
                    Label("設定照片權限", systemImage: "photo.on.rectangle.angled")
                }
                .accessibilityIdentifier("wallAllowAllPhotosItem")
            }
            Button(role: .destructive) {
                listModel.requestDeletion(of: model.profileID)
            } label: {
                Label("刪除相簿", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .tint(.primary)
        .accessibilityLabel("更多")
        .accessibilityIdentifier("wallMoreButton")
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.content {
        case .photos: wall
        case .empty: emptyState
        case .needsPermission: PhotoAccessView()
        case .permissionIntro:
            PhotoPermissionIntroView(isRequesting: model.isRequestingAccess) {
                Task { await model.continueFromIntro() }
            }
        }
    }

    private var showsBottomBar: Bool {
        model.content == .photos || model.content == .empty
    }

    private var wall: some View {
        GeometryReader { proxy in
            let side = Self.cellSide(forWidth: proxy.size.width)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.sections) { section in
                            Text(section.title)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundColor(CameraTheme.inkSecondary)
                                .padding(.horizontal, 12)
                                .padding(.top, 10)
                                .padding(.bottom, 4)
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: Self.columnSpacing),
                                                     count: Self.columnCount),
                                      spacing: Self.columnSpacing) {
                                ForEach(section.cells) { cell in
                                    PhotoWallCell(cell: cell, side: side, library: listModel.library,
                                                  isSelecting: model.isSelecting,
                                                  isSelected: model.selectedIDs.contains(cell.id)) {
                                        if model.isSelecting { model.toggle(cell.id) } else { viewerPhotoID = cell.id }
                                    }
                                    .id(cell.id)
                                    .onGeometryChange(for: CGRect.self) {
                                        $0.frame(in: .named(Self.viewportSpace))
                                    } action: { frame in
                                        slide.frames[cell.id] = frame
                                    }
                                }
                            }
                            // The lazy grid's own height is an estimate until
                            // every row is built; a wrong one leaves the wall
                            // a row off the newest photo (#774).
                            .frame(height: Self.gridHeight(count: section.cells.count, side: side), alignment: .top)
                        }
                    }
                    .padding(.horizontal, Self.columnSpacing)
                    .padding(.bottom, 8)
                    // Fills what the card leaves, no more: a wall taller than
                    // that scrolls under the card's slot, where a tap meant
                    // for the hidden card ticks a photo (#793).
                    .frame(minHeight: max(0, proxy.size.height - (showsComparisonSlot ? comparisonInset : 0)),
                           alignment: .top)
                    .id(Self.contentID)
                    .gesture(WallSlideGesture(isEnabled: model.isSelecting, space: .named(Self.viewportSpace),
                                              canBegin: { [slide, model] point in
                                                  slide.index(at: point, in: model.photoIDs, tolerance: side) != nil
                                              }) { phase in
                        handleSlide(phase, side: side, height: proxy.size.height, scroller: scroller)
                    })
                }
                .defaultScrollAnchor(.bottom)
                // The anchor alone now and then loses the bottom when the bars
                // and the card's inset arrive after the first layout, leaving
                // the wall on the oldest photo: put it back until the wall has
                // been scrolled by a finger or an animation (#827).
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    Self.heightBelowViewport(contentHeight: geometry.contentSize.height,
                                             offset: geometry.contentOffset.y,
                                             containerHeight: geometry.containerSize.height,
                                             insets: geometry.contentInsets)
                } action: { _, below in
                    if staysOnNewest, below > 1 { scroller.scrollTo(Self.contentID, anchor: .bottom) }
                }
                .onScrollPhaseChange { _, phase in
                    if phase != .idle { staysOnNewest = false }
                }
                // The comparison card sits in the top inset, not above the
                // scroll view, so the wall still opens on the newest photo.
                // While selecting it is hidden but keeps its slot: a changing
                // inset would move the wall away from where it was (#725).
                .safeAreaInset(edge: .top, spacing: 0) {
                    if showsComparisonSlot, let comparison = model.comparison {
                        comparisonBanner(comparison)
                            .background(CameraTheme.background)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { comparisonInset = $0 }
                            .opacity(model.showsComparison ? 1 : 0)
                            .allowsHitTesting(model.showsComparison)
                    }
                }
                // A slide owns the finger: the wall moves only by the edge
                // auto-scroll until it ends.
                .scrollDisabled(isSliding)
                // Frames outlive a cell the lazy grid recycles, so a slide
                // starting on a cell just brought back still finds it; only
                // photos gone from the wall drop out.
                .onChange(of: model.photoIDs) { _, ids in slide.prune(keeping: ids) }
            }
            .onAppear { preheat(side: side) }
            .accessibilityIdentifier("photoWall")
        }
        .coordinateSpace(.named(Self.viewportSpace))
    }

    private static let viewportSpace = "photoWallViewport"
    private static let contentID = "photoWallContent"

    /// How much of the wall lies below the scroll view's bottom edge, in
    /// whole points; zero or less when the wall is on its newest row (#827).
    static func heightBelowViewport(contentHeight: CGFloat, offset: CGFloat,
                                    containerHeight: CGFloat, insets: EdgeInsets) -> CGFloat {
        (contentHeight - (offset + containerHeight + insets.top + insets.bottom)).rounded()
    }

    /// The card's slot is in the top inset, shown or hidden by selection.
    private var showsComparisonSlot: Bool {
        model.content == .photos && model.comparison != nil
    }

    // MARK: - Slide selection (FR-17.12)

    /// Ticks the range the finger slides over. Only a slide that starts
    /// sideways selects (the gesture declines vertical starts, which scroll),
    /// the way 「照片」 does. Near the top or bottom edge the wall scrolls a row
    /// at a time and the range follows the finger.
    @discardableResult
    private func handleSlide(_ phase: WallSlideGesture.Phase, side: CGFloat, height: CGFloat,
                             scroller: ScrollViewProxy) -> Bool {
        switch phase {
        case let .began(point):
            guard let index = slide.index(at: point, in: model.photoIDs, tolerance: side) else { return false }
            isSliding = true
            // The edge scrolling of a slide is the user's scrolling too (#827).
            staysOnNewest = false
            slide.finger = point
            model.beginDrag(at: index)
            slide.startAutoScroll { [model] in
                autoScroll(side: side, height: height, scroller: scroller, model: model)
            }
        case let .moved(point):
            guard isSliding else { return false }
            slide.finger = point
            if let index = slide.index(at: point, in: model.photoIDs, tolerance: side) {
                model.dragSelection(to: index)
            }
        case .ended:
            guard isSliding else { return false }
            isSliding = false
            slide.stop()
            model.endDrag()
        }
        return true
    }

    /// One auto-scroll step: with the finger within `edge` of the top or
    /// bottom, brings the next row into view, then re-reads the finger.
    private func autoScroll(side: CGFloat, height: CGFloat, scroller: ScrollViewProxy, model: PhotoWallModel) {
        let edge: CGFloat = 60
        guard let finger = slide.finger else { return }
        let ids = model.photoIDs
        let visible = ids.indices.filter { index in
            guard let frame = slide.frames[ids[index]] else { return false }
            return frame.maxY > 0 && frame.minY < height
        }
        if finger.y > height - edge, let last = visible.last, last + 1 < ids.count {
            let target = min(last + Self.columnCount, ids.count - 1)
            withAnimation(.linear(duration: WallSlideTracker.step)) { scroller.scrollTo(ids[target], anchor: .bottom) }
        } else if finger.y < edge, let first = visible.first, first > 0 {
            let target = max(first - Self.columnCount, 0)
            withAnimation(.linear(duration: WallSlideTracker.step)) { scroller.scrollTo(ids[target], anchor: .top) }
        } else {
            return
        }
        if let index = slide.index(at: finger, in: ids, tolerance: side) { model.dragSelection(to: index) }
    }

    /// The height of a section of `count` squares, known without building its
    /// rows (#774).
    static func gridHeight(count: Int, side: CGFloat) -> CGFloat {
        let rows = CGFloat((count + columnCount - 1) / columnCount)
        return rows * side + max(0, rows - 1) * columnSpacing
    }

    /// The square side that fits three columns in `width` (FR-17.3).
    static func cellSide(forWidth width: CGFloat) -> CGFloat {
        let gaps = columnSpacing * CGFloat(columnCount - 1) + columnSpacing * 2
        return max(1, floor((width - gaps) / CGFloat(columnCount)))
    }

    /// Warms the newest thumbnails, the ones the wall opens on.
    private func preheat(side: CGFloat) {
        let scale = UIScreen.main.scale
        listModel.library.startCaching(ids: Array(model.photoIDs.suffix(60)),
                                       targetSize: CGSize(width: side * scale, height: side * scale))
    }

    /// "前往設定 ›" joined with word joiners so it never breaks across lines.
    private static let settingsLinkText = "前往設定 ›".map(String.init).joined(separator: "\u{2060}")

    /// Limited access notice on top of the wall: the text opens Settings,
    /// the xmark dismisses (§7.3).
    private var limitedBanner: some View {
        HStack(spacing: 0) {
            Button { model.openLimitedAccessSettings() } label: {
                (Text("目前沒有開放完整權限，照片不會和原生相簿同步。")
                    .foregroundColor(CameraTheme.inkSecondary)
                    + Text(Self.settingsLinkText)
                    .foregroundColor(CameraTheme.activeText))
                    .font(.system(size: 12.5))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 16)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("limitedAccessBannerSettings")
            Button { model.dismissLimitedNotice() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(CameraTheme.inkSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("關閉提示")
            .accessibilityIdentifier("limitedAccessBannerDismiss")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("limitedAccessBanner")
    }

    /// Full access with fallback photos outside the album: 加進相簿 adds
    /// them in one tap and the notice goes once they are in (#680). No close
    /// button.
    private var albumSyncNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.stack.badge.plus")
                .font(.system(size: 20))
                .foregroundColor(CameraTheme.active)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.albumSyncTitle)
                    .font(.footnote.weight(.bold))
                    .foregroundColor(CameraTheme.ink)
                Text("開放完整權限前拍的")
                    .font(.footnote)
                    .foregroundColor(CameraTheme.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task { await model.addFallbackPhotosToAlbum() }
            } label: {
                ZStack {
                    Text("加進相簿")
                        .font(.footnote.weight(.heavy))
                        .opacity(model.isSyncingAlbum ? 0 : 1)
                    if model.isSyncingAlbum {
                        ProgressView().tint(CameraTheme.inkOnAccent)
                    }
                }
                .foregroundColor(CameraTheme.inkOnAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(CameraTheme.accent))
                .fixedSize()
            }
            .buttonStyle(.plain)
            .disabled(model.isSyncingAlbum)
            .accessibilityLabel("加進相簿")
            .accessibilityIdentifier("wallAlbumSyncButton")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wallAlbumSyncNotice")
    }

    // MARK: - Comparison card (#725)

    /// The earliest × latest pair over the wall, not scrolling with it:
    /// expanded, two 44pt thumbnails with their day texts and two lines;
    /// collapsed, a 40pt row. The text area opens the sheet, the chevron
    /// at the right collapses or expands.
    private func comparisonBanner(_ comparison: PhotoWallModel.Comparison) -> some View {
        let collapsed = model.isComparisonCollapsed
        return HStack(spacing: 0) {
            Button { openComparison() } label: {
                HStack(spacing: 10) {
                    comparisonPair(comparison, side: collapsed ? 28 : 44, showsText: !collapsed)
                    if collapsed {
                        Text("對比圖")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(CameraTheme.ink)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(comparison.title)
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundColor(CameraTheme.ink)
                                .lineLimit(1)
                            Text(comparison.subtitle)
                                .font(.system(size: 11))
                                .foregroundColor(CameraTheme.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if !collapsed {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(CameraTheme.inkTertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("對比圖，\(comparison.title)，\(comparison.subtitle)")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("comparisonBannerOpen")
            .accessibilityHidden(!model.showsComparison)
            Button { model.toggleComparisonCollapsed() } label: {
                Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(CameraTheme.inkTertiary)
                    .frame(width: 44, height: collapsed ? 40 : 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? "展開對比圖" : "收合對比圖")
            .accessibilityIdentifier("comparisonBannerToggle")
            .accessibilityHidden(!model.showsComparison)
        }
        .padding(.leading, 10)
        .padding(.vertical, collapsed ? 0 : 8)
        .frame(height: collapsed ? 40 : nil)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.systemBackground)))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comparisonBanner")
    }

    /// The two thumbnails side by side, 2pt apart, rounded on their outer
    /// sides; expanded, each with its day text like a wall cell, smaller.
    private func comparisonPair(_ comparison: PhotoWallModel.Comparison, side: CGFloat, showsText: Bool) -> some View {
        HStack(spacing: 2) {
            comparisonThumbnail(comparison.earliestID, texts: comparison.earliestTexts, side: side,
                                showsText: showsText,
                                corners: .init(topLeading: 8, bottomLeading: 8))
            comparisonThumbnail(comparison.latestID, texts: comparison.latestTexts, side: side,
                                showsText: showsText,
                                corners: .init(bottomTrailing: 8, topTrailing: 8))
        }
        .accessibilityHidden(true)
    }

    private func comparisonThumbnail(_ id: String, texts: [String], side: CGFloat, showsText: Bool,
                                     corners: RectangleCornerRadii) -> some View {
        ComparisonThumbnail(photoID: id, side: side, library: listModel.library, corners: corners)
            .overlay(alignment: .bottomLeading) {
                if showsText {
                    ViewThatFits(in: .horizontal) {
                        ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                            Text(text).lineLimit(1)
                        }
                    }
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundColor(CameraTheme.inkOnPhoto)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
                    .frame(maxWidth: side - 6, alignment: .leading)
                    .padding(.leading, 3)
                    .padding(.bottom, 2)
                }
            }
    }

    private func openComparison() {
        model.openComparison(resolveFont: { [styleCenter] style in
            OverlayMetrics.resolvedFont(for: style, availability: styleCenter.fontLibrary)
        })
    }

    /// Swiping the sheet away is 取消; it cannot be swiped while exporting.
    private var comparisonBinding: Binding<ComparisonModel?> {
        Binding(get: { model.comparisonSheet }, set: { if $0 == nil { model.comparisonSheet?.cancel() } })
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("還沒有照片")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(CameraTheme.ink)
            Text(model.emptyMessage)
                .font(.system(size: 13))
                .foregroundColor(CameraTheme.inkSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wallEmptyState")
    }

    // MARK: - Selection bar (FR-17.13)

    /// 匯出｜刪除 in place of the bottom bar; both off with nothing ticked,
    /// 匯出 also off when every ticked photo is 日期不明.
    private var selectionBar: some View {
        SelectionActionBar {
            SelectionActionButton(title: "匯出", systemImage: "square.and.arrow.up", color: CameraTheme.ink) {
                model.beginBatchExport()
            }
            .disabled(!model.canExportSelection)
            .accessibilityIdentifier("wallExportButton")
            // A spinner while the ticked photos are being removed or deleted (#805).
            SelectionActionButton(title: "刪除", systemImage: "trash", color: SelectionActionButton.destructive,
                                  isBusy: model.isRemovingSelection) {
                showsRemoveOrDelete = true
            }
            .disabled(!model.canRemoveSelection)
            .accessibilityIdentifier("wallDeleteButton")
            // Anchored to 刪除 itself so the popover's arrow points at it.
            .removeOrDeleteDialog(isPresented: $showsRemoveOrDelete,
                                  title: RemoveOrDeleteDialog.title(recordName: model.title,
                                                                    count: model.selectedIDs.count),
                                  recordName: model.title,
                                  count: model.selectedIDs.count,
                                  onRemove: { Task { await model.removeSelected() } },
                                  onDelete: { Task { await model.deleteSelected() } })
        }
    }

    /// The busy capsule while 加入照片 runs (#805), else the toast, in the
    /// same place.
    @ViewBuilder
    private var toastOverlay: some View {
        if let text = model.addingPhotosText {
            BusyToastView(message: text)
                .padding(.bottom, 90)
                .transition(.opacity)
                .accessibilityIdentifier("busyToast")
        } else if let toastState = model.toastState {
            ToastView(state: toastState)
                .padding(.bottom, 90)
                .transition(.opacity)
                .animation(.easeInOut, value: toastState.id)
                .accessibilityIdentifier("wallToast")
        }
    }

    // MARK: - Bottom bar (FR-17.6)

    /// 加入照片 as an icon key on the left, 拍照 as the wide primary capsule
    /// filling the rest (#774).
    private var bottomBar: some View {
        PrimaryActionBar {
            BarIconButton(systemImage: "photo.badge.plus", label: "加入照片", color: CameraTheme.ink) {
                guard model.beginAddingPhotos() else { return }
                #if DEBUG
                // UI tests: the picked photos come from the launch arguments.
                if let ids = UITestAddPhotos.pickedIDs() {
                    Task { await model.addPhotos(ids: ids) }
                    return
                }
                #endif
                showsPicker = true
            }
            // Off while an add runs, so it cannot be started twice (#805).
            .disabled(!model.canAddPhotos)
            .accessibilityIdentifier("addPhotosButton")
            PrimaryCapsuleButton(title: "拍照", systemImage: "camera") {
                // Hidden under the camera: re-reading the album on each save
                // ran on the main thread mid capture flight and made it
                // stutter. `cameraDidClose` reads once and follows again.
                model.stopObservingLibrary()
                listModel.pauseLibraryUpdates()
                camera = CameraSession(model: makeCameraModel(model.profileID))
            }
            .accessibilityIdentifier("wallCameraButton")
        }
    }

    private func cameraDidClose() {
        let selected = cameraReturnRecordID ?? model.profileID
        cameraReturnRecordID = nil
        listModel.resumeLibraryUpdates()
        if !listModel.cameraDidClose(openedFrom: model.profileID, selected: selected) {
            model.reload()
            model.startObservingLibrary()
        }
    }

    /// Debug UI tests: `-UITestOpenExport` opens the newest photo once per
    /// launch, whose viewer then opens its export page (#620).
    private func openNewestIfRequested() {
        #if DEBUG
        guard let newest = model.photoIDs.last, UITestExportLaunch.consumeViewer() else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { viewerPhotoID = newest }
        #endif
    }

    /// Swiping the preview away is 取消; the other phases cannot be swiped.
    private var batchExportBinding: Binding<BatchExportModel?> {
        Binding(get: { model.batchExport }, set: { if $0 == nil { model.batchExport?.cancel() } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }
}

/// One opening of the camera: its model lives exactly as long as the cover.
private struct CameraSession: Identifiable {
    let id = UUID()
    let model: CameraScreenModel
}

/// One square of the wall: the photo's thumbnail, aspect-filled, with its day
/// mark at the lower left (FR-17.3, FR-17.4). The comparison picker reuses it
/// outside selection mode, ticking only the current photo (#725).
struct PhotoWallCell: View {
    let cell: PhotoWallModel.Cell
    let side: CGFloat
    let library: any RecordAlbumLibrary
    var isSelecting = false
    var isSelected = false
    /// VoiceOver reads the day text outside selection mode too (the picker).
    var labelsDayText = false
    var onSelect: () -> Void

    @State private var thumbnail: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Button(action: onSelect) {
                ZStack {
                    CameraTheme.fill
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: side, height: side)
                    }
                }
                .frame(width: side, height: side)
                .clipped()
                // A ticked photo shrinks inside a tinted square (D8 ②).
                .scaleEffect(isSelected ? 0.9 : 1)
                .frame(width: side, height: side)
                .background(isSelected ? CameraTheme.active.opacity(0.12) : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("photoCell")

            // The longest text that fits: each next one drops the smallest unit,
            // the type never shrinks (#722). The tick circle (22 + 5 pt) takes
            // its share of the width while selecting.
            ViewThatFits(in: .horizontal) {
                ForEach(Array(cell.dayTexts.enumerated()), id: \.offset) { _, text in
                    Text(text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundColor(cell.isBeforeStart ? CameraTheme.inkOnPhotoBeforeStart : CameraTheme.inkOnPhoto)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
            .frame(maxWidth: side - 12 - (isSelecting || isSelected ? 27 : 0), alignment: .leading)
            .padding(.leading, 6 + inset)
            .padding(.bottom, 5 + inset)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cell.dayTexts[0])
            .accessibilityIdentifier("photoDayLabel")

            if isSelecting || isSelected { checkmark }
        }
        .frame(width: side, height: side)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        // Cancelled when the cell scrolls away, which cancels the request.
        .task(id: cell.id) {
            let pixels = side * displayScale
            thumbnail = await library.thumbnail(id: cell.id, targetSize: CGSize(width: pixels, height: pixels))
        }
    }

    /// "照片" normally; the full day text, with "，已選取" when ticked, while selecting (FR-17.12).
    private var accessibilityLabel: String {
        guard isSelecting || labelsDayText else { return "照片" }
        return isSelected ? "\(cell.dayTexts[0])，已選取" : cell.dayTexts[0]
    }

    /// How far a ticked photo's edges move in (its 0.9 scale): the day mark
    /// and the tick move with them, keeping their distance from the photo's
    /// edges; their sizes stay.
    private var inset: CGFloat { isSelected ? side * 0.05 : 0 }

    /// The tick at the lower right: an empty ring, or a filled check.
    private var checkmark: some View {
        ZStack {
            if isSelected {
                // White only behind the check mark, inside the filled circle,
                // so no white rim shows around it.
                Circle().fill(Color.white).padding(3)
                Image(systemName: "checkmark.circle.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundColor(CameraTheme.active)
            } else {
                Circle().fill(Color.black.opacity(0.18))
                Circle().strokeBorder(Color.white, lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
        .padding(5 + inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// What slide selection needs outside view state: each cell's last known
/// frame in the wall's viewport, the finger, and the auto-scroll loop.
/// Writing frames here does not redraw the wall.
@MainActor
final class WallSlideTracker {
    /// Seconds between auto-scroll steps.
    static let step: TimeInterval = 0.12

    var frames: [String: CGRect] = [:]
    var finger: CGPoint?
    private var autoScrollTask: Task<Void, Never>?

    /// The wall index of the cell under `point`, or of the nearest cell
    /// within `tolerance` when the point falls in a gap or on a month title.
    func index(at point: CGPoint, in ids: [String], tolerance: CGFloat) -> Int? {
        let live = Set(ids)
        let candidates = frames.filter { live.contains($0.key) }
        guard let id = Self.nearestCell(to: point, in: candidates, maxDistance: tolerance) else { return nil }
        return ids.firstIndex(of: id)
    }

    /// Drops frames of photos no longer on the wall.
    func prune(keeping ids: [String]) {
        let live = Set(ids)
        frames = frames.filter { live.contains($0.key) }
    }

    /// The id of the frame containing `point`; otherwise the one whose centre
    /// is nearest, if no farther than `maxDistance`.
    static func nearestCell(to point: CGPoint, in frames: [String: CGRect], maxDistance: CGFloat) -> String? {
        if let hit = frames.first(where: { $0.value.contains(point) }) { return hit.key }
        let nearest = frames
            .map { (id: $0.key, distance: hypot($0.value.midX - point.x, $0.value.midY - point.y)) }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= maxDistance else { return nil }
        return nearest.id
    }

    func startAutoScroll(_ tick: @escaping @MainActor () -> Void) {
        autoScrollTask?.cancel()
        autoScrollTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.step))
                guard !Task.isCancelled else { return }
                tick()
            }
        }
    }

    func stop() {
        autoScrollTask?.cancel()
        autoScrollTask = nil
        finger = nil
    }
}

/// A pan that only begins sideways and on a cell, so vertical drags still
/// scroll the wall (FR-17.12). The wall's scroll pan waits for it to fail.
/// Reports locations in `space`.
struct WallSlideGesture: UIGestureRecognizerRepresentable {
    enum Phase {
        case began(CGPoint)
        case moved(CGPoint)
        case ended
    }

    var isEnabled: Bool
    var space: NamedCoordinateSpace
    /// Whether a slide may start from this point (in `space`).
    var canBegin: (CGPoint) -> Bool
    /// Handles a phase; returning false from `.began` drops the slide.
    var onChange: (Phase) -> Bool

    /// Whether a pan that has moved `translation` so far is sideways enough
    /// to select rather than scroll.
    static func shouldBegin(translation: CGPoint) -> Bool {
        abs(translation.x) > abs(translation.y)
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        let coordinator = Coordinator()
        coordinator.converter = converter
        coordinator.space = space
        coordinator.canBegin = canBegin
        return coordinator
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        recognizer.maximumNumberOfTouches = 1
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
        context.coordinator.space = space
        context.coordinator.canBegin = canBegin
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let point = context.converter.location(in: space)
        switch recognizer.state {
        case .began:
            // Start from where the finger first went down, not where the pan
            // was recognized, so the first photo is the one touched.
            let moved = recognizer.translation(in: recognizer.view)
            guard onChange(.began(CGPoint(x: point.x - moved.x, y: point.y - moved.y))) else {
                // Nothing to select from here: cancel rather than hold the
                // finger doing nothing.
                recognizer.isEnabled = false
                recognizer.isEnabled = isEnabled
                return
            }
            _ = onChange(.moved(point))
        case .changed:
            _ = onChange(.moved(point))
        case .ended, .cancelled, .failed:
            _ = onChange(.ended)
        default:
            break
        }
    }

    /// Decides when the slide may begin and makes the scroll view's pan wait
    /// for it.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var converter: CoordinateSpaceConverter?
        var space: NamedCoordinateSpace?
        var canBegin: ((CGPoint) -> Bool)?

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let moved = pan.translation(in: pan.view)
            guard WallSlideGesture.shouldBegin(translation: moved) else { return false }
            guard let converter, let space, let canBegin else { return true }
            let point = converter.location(in: space)
            return canBegin(CGPoint(x: point.x - moved.x, y: point.y - moved.y))
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer.view is UIScrollView
        }
    }
}
