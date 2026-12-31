import SwiftUI

/// The home screen of 2.0: the 紀錄 list (PRD 2.0 FR-16, D-7 screen 1).
///
/// A large title, `plus` at the top right, then one plain row per record: no
/// thumbnail, no style preview, no frame. Tapping a row pushes that record's
/// photo wall (#618); the camera opens from the wall.
struct RecordListView: View {
    @ObservedObject var model: RecordListModel
    /// The font path and style editors the export page edits through.
    let styleCenter: StyleEditingCenter
    /// Builds the camera for a record each time it opens (#621).
    let makeCameraModel: @MainActor (UUID) -> CameraScreenModel
    /// Debug UI tests: enter the first record at launch, skipping the list.
    var opensFirstRecordAtLaunch = false

    @State private var didOpenAtLaunch = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $model.path) {
            VStack(spacing: 0) {
                if model.rows.isEmpty {
                    emptyState
                } else {
                    list
                }
                if !model.rows.isEmpty, let footer = model.footerText {
                    Text(footer)
                        .scaledSystemFont(size: 12.5, relativeTo: .footnote)
                        .foregroundColor(CameraTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier("recordListFooter")
                }
            }
            .background(CameraTheme.background.ignoresSafeArea())
            .navigationTitle("相簿")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.addRecord()
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 34, height: 34)
                            .background {
                                // A soft glow on 「＋」 while there is no record (#763).
                                if model.rows.isEmpty {
                                    Circle().fill(CameraTheme.accent.opacity(0.45))
                                }
                            }
                    }
                    .accessibilityLabel("新增相簿")
                    .accessibilityIdentifier("addRecordButton")
                }
            }
            .navigationDestination(for: RecordRoute.self) { route in
                switch route {
                case let .wall(id):
                    // Keyed by record: back from the camera on another record
                    // swaps the wall in place (#655), which must build that
                    // record's own model rather than keep the old one.
                    PhotoWallView(profileID: id, listModel: model, styleCenter: styleCenter,
                                  makeCameraModel: makeCameraModel)
                        .id(id)
                case let .editor(id):
                    RecordEditorView(model: model, profileID: id)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if model.rows.isEmpty && model.path.isEmpty { firstRecordTip }
        }
        .tint(CameraTheme.active)
        // Text follows the system size up to here, as the rules form does (#782).
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .preferredColorScheme(.light)
        .confirmationDialog(model.deletionCandidate.map { "刪除這本相簿？\(model.deletionMessage(for: $0))" } ?? "刪除這本相簿？",
                            isPresented: deletionBinding,
                            titleVisibility: .visible,
                            presenting: model.deletionCandidate) { candidate in
            Button("刪除「\(candidate.name)」", role: .destructive) { model.confirmDeletion() }
            Button("取消", role: .cancel) { model.cancelDeletion() }
        }
        .alert("無法完成", isPresented: errorBinding) {
            Button("好") { model.lastError = nil }
        } message: {
            if let error = model.lastError as? ProfileStoreError {
                Text(error.displayMessage)
            } else if model.lastError is RecordAlbumError {
                Text(RecordListModel.albumCreationFailedMessage)
            }
        }
        // A photo that failed to save after its camera closed (#621).
        .alert("無法完成拍照", isPresented: captureFailureBinding, presenting: model.captureFailure) { error in
            if error.showsSettingsAction {
                Button("前往設定") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
            }
            Button("好", role: .cancel) { model.dismissCaptureFailure() }
        } message: { error in
            Text(error.message)
        }
        .alert("設定檔讀取失敗，已重設。", isPresented: corruptionAlertBinding) {
            Button("好") { model.dismissCorruptionRecoveredAlert() }
        }
        .onAppear {
            model.startObservingLibrary()
            model.sceneDidBecomeActive()
            openFirstRecordIfRequested()
        }
        // PRD 0.3 FR-5.15: settle the fonts on the device at launch, the last
        // opened record's first, so the export page has them.
        .task { await styleCenter.prepareFontsAtLaunch() }
        // FR-16.11: downloads do not continue in the background.
        // Back from Settings with full access, records made before it get
        // their albums (FR-21.6).
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { styleCenter.sceneDidEnterBackground() }
            if phase == .active { model.sceneDidBecomeActive() }
        }
    }

    // MARK: - Pieces

    /// No record yet: a short line in the middle, the bubble points at 「＋」 (#763).
    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("還沒有相簿")
                .scaledSystemFont(size: 17, weight: .semibold, relativeTo: .headline)
                .foregroundColor(CameraTheme.ink)
            Text("按右上角「＋」建立")
                .scaledSystemFont(size: 13, relativeTo: .footnote)
                .foregroundColor(CameraTheme.inkSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recordListEmptyState")
    }

    /// The bubble under 「＋」. A custom overlay rather than a system popover,
    /// which would cover the button it points at. Tapping it is tapping 「＋」.
    private var firstRecordTip: some View {
        Button {
            model.addRecord()
        } label: {
            VStack(alignment: .trailing, spacing: 0) {
                BubbleArrow()
                    .fill(CameraTheme.popoverBackground)
                    .frame(width: 18, height: 9)
                    .padding(.trailing, 20)
                VStack(alignment: .leading, spacing: 4) {
                    Text("先建立第一本相簿")
                        .scaledSystemFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                        .foregroundColor(CameraTheme.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("按右上角「＋」，選要從哪一天開始算。")
                        .scaledSystemFont(size: 13, relativeTo: .footnote)
                        .foregroundColor(CameraTheme.inkSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(width: 240, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(CameraTheme.popoverBackground)
                )
            }
            .shadow(color: CameraTheme.popoverShadow, radius: 12, x: 0, y: 8)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 12)
        .padding(.top, 50)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("firstRecordTip")
    }

    private var list: some View {
        List {
            ForEach(model.rows) { row in
                Button {
                    model.openWall(id: row.id)
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                                .scaledSystemFont(size: 17, weight: .semibold, relativeTo: .headline)
                                .foregroundColor(CameraTheme.ink)
                                .lineLimit(2)
                            Text(row.subtitle)
                                .scaledSystemFont(size: 13, relativeTo: .footnote, monospacedDigit: true)
                                .foregroundColor(CameraTheme.inkSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(CameraTheme.inkTertiary)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.name)，\(row.subtitle)")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("recordRow")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if model.canDelete {
                        Button(role: .destructive) {
                            model.requestDeletion(of: row.id)
                        } label: {
                            Text("刪除")
                        }
                        // The stack's tint would paint this like 編輯 (#776).
                        .tint(SelectionActionButton.destructive)
                        .accessibilityIdentifier("recordDeleteButton")
                    }
                    Button {
                        model.edit(id: row.id)
                    } label: {
                        Text("編輯")
                    }
                    .tint(CameraTheme.active)
                    .accessibilityIdentifier("recordEditButton")
                }
            }
            // Press and hold a row, then drag it: the order is the user's own (#770).
            .onMove { source, destination in
                model.moveRecords(fromOffsets: source, toOffset: destination)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("recordList")
    }

    // MARK: - Opening a record

    private func openFirstRecordIfRequested() {
        guard opensFirstRecordAtLaunch, !didOpenAtLaunch, let first = model.rows.first else { return }
        didOpenAtLaunch = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { model.openWall(id: first.id) }
    }

    private var deletionBinding: Binding<Bool> {
        Binding(get: { model.deletionCandidate != nil }, set: { if !$0 { model.cancelDeletion() } })
    }

    private var captureFailureBinding: Binding<Bool> {
        Binding(get: { model.captureFailure != nil },
                set: { if !$0 { model.dismissCaptureFailure() } })
    }

    private var corruptionAlertBinding: Binding<Bool> {
        Binding(get: { model.showsCorruptionRecoveredAlert },
                set: { if !$0 { model.dismissCorruptionRecoveredAlert() } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })
    }
}


/// The upward triangle of the first-record bubble.
private struct BubbleArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
