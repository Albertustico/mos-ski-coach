import MosCoachCore
import PhotosUI
import SwiftUI
import UIKit

/// Photos of a ski day. The picker hands over only the chosen pictures, so the app needs no access to the library.
struct DayPhotosCard: View {
    let date: Date
    @State private var photos: [URL] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var open: Photo?
    @State private var failed = false
    private let store = DayPhotos()
    private struct Photo: Identifiable { let url: URL; var id: URL { url } }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Caps("Photos", size: 12, color: MosColor.text)
                Spacer()
                PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                    Image(systemName: "plus").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Add photos")
            }
            if photos.isEmpty {
                Text("Add photos of this day. They stay on this iPhone.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        ForEach(photos, id: \.self) { url in
                            Button { open = Photo(url: url) } label: { StoredPhoto(url: url, side: 320).frame(width: 110, height: 140).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) }
                                .accessibilityLabel("Open photo")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
        .onAppear { photos = store.list(date) }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { @MainActor in
                for item in items {
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else { failed = true; continue }
                        try store.add(data, on: date)
                    } catch { failed = true }
                }
                photos = store.list(date)
            }
        }
        .sheet(item: $open) { photo in
            PhotoSheet(url: photo.url) {
                do { try store.remove(photo.url) } catch { failed = true }
                photos = store.list(date)
            }
        }
        .alert("A photo could not be saved or removed.", isPresented: $failed) { Button("OK") {} }
    }
}

/// Scaled down while it is read, so that large pictures do not fill the memory.
private struct StoredPhoto: View {
    let url: URL
    let side: CGFloat
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { MosColor.tile }
        }
        .task(id: url) { image = await UIImage(contentsOfFile: url.path)?.byPreparingThumbnail(ofSize: fitted()) }
    }
    private func fitted() -> CGSize {
        guard let size = UIImage(contentsOfFile: url.path)?.size, size.width > 0, size.height > 0 else { return CGSize(width: side, height: side) }
        let scale = min(1, side / min(size.width, size.height))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

private struct PhotoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let remove: () -> Void
    @State private var asking = false
    var body: some View {
        VStack(spacing: 14) {
            StoredPhoto(url: url, side: 1200).frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            Button("Done") { dismiss() }.buttonStyle(BigButtonStyle(filled: true))
            Button("Remove photo", role: .destructive) { asking = true }.buttonStyle(BigButtonStyle())
        }
        .padding(16).background(MosColor.background)
        .confirmationDialog("Remove this photo from the day?", isPresented: $asking, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { remove(); dismiss() }
        } message: { Text("The picture in your photo library stays.") }
    }
}
