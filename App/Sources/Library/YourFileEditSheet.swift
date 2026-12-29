import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import YTMCore
import YTMPlayback

/// Hibiki's file editing: each file's own title, artist, jacket and `.lrc` lyrics over its song's.
struct YourFileEditSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(app.player.files.entries) { entry in
                NavigationLink {
                    YourFileEditForm(entry: entry)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(url: entry.track.thumbnail, size: 44, radius: 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: entry.track.title).lineLimit(1)
                            Text(verbatim: entry.track.artistNames)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if entry.hasLyrics {
                            IconView(icon: .lyrics, size: 18, colour: .secondary)
                                .accessibilityLabel("Lyrics file attached")
                        }
                    }
                }
            }
            .navigationTitle("Edit files")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct YourFileEditForm: View {
    let entry: YourFileEntry

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var artist: String
    @State private var photo: PhotosPickerItem?
    @State private var pickingLyrics = false
    @State private var hasLyrics: Bool
    @State private var confirmingRemove = false

    init(entry: YourFileEntry) {
        self.entry = entry
        _title = State(initialValue: entry.track.title)
        _artist = State(initialValue: entry.track.artistNames)
        _hasLyrics = State(initialValue: entry.hasLyrics)
    }

    private static let lrc = UTType(filenameExtension: "lrc") ?? .plainText

    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    ArtworkView(url: currentThumbnail, size: 160, radius: 12, pixelEdge: ImagePipeline.cardEdge)
                    Spacer()
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    Text("Choose artwork")
                }
                Button("Remove artwork", role: .destructive) {
                    app.player.files.setArtwork(entry.id, data: nil)
                }
            }
            Section {
                TextField("Title", text: $title)
                TextField("Artist", text: $artist)
            }
            Section {
                Button(hasLyrics ? "Replace lyrics file (.lrc)" : "Attach lyrics file (.lrc)") {
                    pickingLyrics = true
                }
                if hasLyrics {
                    Button("Remove lyrics file", role: .destructive) {
                        app.player.files.setLyrics(entry.id, text: nil)
                        hasLyrics = false
                    }
                }
            }
            Section {
                Button("Remove file", role: .destructive) { confirmingRemove = true }
            }
        }
        .navigationTitle("Edit file")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    app.player.files.update(entry.id, title: title, artist: artist)
                    dismiss()
                }
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let jpeg = Self.jacketJPEG(data) {
                    app.player.files.setArtwork(entry.id, data: jpeg)
                } else {
                    app.showToast("Couldn't read that picture.")
                }
                photo = nil
            }
        }
        .fileImporter(isPresented: $pickingLyrics, allowedContentTypes: [Self.lrc, .plainText]) { result in
            switch result {
            case .success(let url):
                if let text = Self.lyricsText(at: url) {
                    app.player.files.setLyrics(entry.id, text: text)
                    hasLyrics = true
                } else {
                    app.showToast("Couldn't read that lyrics file.")
                }
            case .failure(let error):
                app.showToast("\(sentence(for: error))")
            }
        }
        .confirmationDialog("Remove this file?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove file", role: .destructive) {
                app.player.files.remove(entry.id)
                dismiss()
            }
        } message: {
            Text("Its song streams again. The file stays in the Files app.")
        }
    }

    /// The entry as saved now, so a jacket just chosen shows before the form closes
    private var currentThumbnail: String? {
        app.player.files.entries.first { $0.id == entry.id }?.track.thumbnail ?? entry.track.thumbnail
    }

    /// A jacket at a size worth keeping, whatever the photo's own
    private static func jacketJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let edge: CGFloat = 800
        let scale = min(1, edge / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let rendered = UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.jpegData(compressionQuality: 0.85)
    }

    static func lyricsText(at url: URL) -> String? {
        guard let data = try? PickedFile.data(at: url, limit: 1_000_000), let data else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS)
    }
}
