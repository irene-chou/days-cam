import SwiftUI

/// Picks the album a record is bound to (PRD 2.0 FR-21.4): "建立新相簿" first,
/// then the user's albums with their photo counts. No thumbnails.
struct AlbumPickerView: View {
    @StateObject var model: AlbumPickerModel

    init(model: AlbumPickerModel) {
        _model = StateObject(wrappedValue: model)
    }

    /// Title bar widths (fraction of the row) of the loading skeleton.
    private static let skeletonTitleWidths: [CGFloat] = [0.55, 0.40, 0.65, 0.35]

    var body: some View {
        List {
            ForEach(model.options) { option in
                Button {
                    Task { await model.select(albumIdentifier: option.id) }
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(.system(size: 17))
                                .foregroundColor(CameraTheme.ink)
                                .lineLimit(1)
                            if let detail = option.detail {
                                Text(detail)
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundColor(CameraTheme.inkSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if option.id == nil, model.isCreatingAlbum {
                            // The album is being created (#805).
                            ProgressView()
                                .accessibilityIdentifier("albumCreating")
                        } else if option.isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(CameraTheme.active)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(option.id == nil && model.isCreatingAlbum)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([option.title, option.detail].compactMap { $0 }.joined(separator: "，"))
                .accessibilityValue(option.id == nil && model.isCreatingAlbum ? "正在建立" : "")
                .accessibilityAddTraits(option.isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("albumOption")
                .listRowBackground(Color.clear)
            }
            if model.isLoading {
                ForEach(Array(Self.skeletonTitleWidths.enumerated()), id: \.offset) { index, width in
                    AlbumSkeletonRow(titleWidth: width)
                        .allowsHitTesting(false)
                        // One element for the whole group: the first row
                        // speaks, the rest stay out of the tree.
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("正在讀取「照片」App 的相簿")
                        .accessibilityHidden(index != 0)
                        .accessibilityIdentifier(index == 0 ? "albumPickerLoading" : "albumPickerLoadingRow")
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(CameraTheme.background.ignoresSafeArea())
        .navigationTitle("「照片」App 相簿")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("albumPicker")
        .task { await model.load() }
        .alert("無法完成", isPresented: errorBinding) {
            Button("好") { model.lastError = nil }
        } message: {
            if let error = model.lastError as? ProfileStoreError {
                Text(error.displayMessage)
            } else if model.lastError is RecordAlbumError {
                Text(RecordListModel.albumCreationFailedMessage)
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })
    }
}

/// A placeholder album row shown while the list loads (#764): same layout as
/// an `albumOption` row, with a left-to-right shimmer unless Reduce Motion
/// is on.
private struct AlbumSkeletonRow: View {
    let titleWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            bar(height: 17, widthFraction: titleWidth)
                .frame(height: 20.5, alignment: .center)
            bar(height: 12, widthFraction: 0.18)
                .frame(height: 16, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { shimmering = true }
        }
    }

    private func bar(height: CGFloat, widthFraction: CGFloat) -> some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: 4)
                .fill(CameraTheme.fill)
                .overlay(shimmer)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .frame(width: proxy.size.width * widthFraction, height: height)
        }
        .frame(height: height)
    }

    @ViewBuilder private var shimmer: some View {
        if !reduceMotion {
            GeometryReader { proxy in
                LinearGradient(colors: [.clear, Color.white.opacity(0.55), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: proxy.size.width * 0.4)
                    .offset(x: shimmering ? proxy.size.width : -proxy.size.width * 0.4)
            }
            .allowsHitTesting(false)
        }
    }
}
