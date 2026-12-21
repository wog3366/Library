import SwiftUI

/// "サムネイル設定" on the home screen: the folder's photos in its order; the one tapped becomes the
/// folder's thumbnail (as "サムネイルに設定" does in the folder).
struct CoverPickerView: View {
    let folder: FolderSummary
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var photos: [PhotoRef] = []

    private static let columns = 4
    private static let spacing: CGFloat = 2

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let side = max(1, (proxy.size.width - Self.spacing * CGFloat(Self.columns - 1)) / CGFloat(Self.columns))
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: Self.columns),
                              spacing: Self.spacing) {
                        ForEach(Array(photos.enumerated()), id: \.element.id) { index, ref in
                            Button {
                                library.setCover(ref.id, for: folder.id)
                                dismiss()
                            } label: {
                                cell(ref, pixelSide: Int(side * displayScale))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(ref.accessibilityDescription)
                            .accessibilityAddTraits(isCover(ref) ? .isSelected : [])
                            .accessibilityIdentifier("cover.\(index)")
                        }
                    }
                }
            }
            .navigationTitle("サムネイル設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
            }
        }
        .onAppear { photos = library.photos(in: folder.id) }
    }

    /// The thumbnail shown now is marked as a selected photo is in the folder.
    private func isCover(_ ref: PhotoRef) -> Bool {
        folder.hasPinnedCover && folder.cover?.id == ref.id
    }

    private func cell(_ ref: PhotoRef, pixelSide: Int) -> some View {
        PhotoThumbnailView(ref: ref, pixelSide: pixelSide)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if isCover(ref) { Color.black.opacity(0.25) }
            }
            .overlay(alignment: .bottomTrailing) {
                if isCover(ref) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, Color.libraryAccent)
                        .background(Circle().fill(Color.white).padding(-1.5))
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(5)
                }
            }
            .contentShape(.rect)
    }
}
