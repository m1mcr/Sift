import AppKit
import ImageIO
import SiftCore
import SiftField
import SwiftUI

extension Model {
    func pickPhotoFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.prompt = "Compare Photos"; panel.message = "Pick a folder of pictures. Sift looks inside it and its folders."
        guard panel.runModal() == .OK, let folder = panel.url?.path else { return }
        comparePhotos(in: folder)
    }
    func comparePhotos(in folder: String) {
        if let why = SimilarPhotos.refusal(folder) { notice = Notice(title: "Sift won't look in there", message: why); return }
        guard !isMatching else { return }
        if folder != photoFolder { similar = nil; similarChosen = []; photosKnown.clear() }
        photoFolder = folder; isMatching = true; matching = SimilarPhotos.Progress()
        // The folder was picked by hand, so macOS already allows it.
        let access = ScanAccess(fullDiskAccess: true), known = photosKnown, before = known.all
        matchTask = Task {
            let work = Task.detached(priority: .utility) {
                await SimilarPhotos.scan(folder, access: access, known: before, pause: { Power.pause }, progress: { step in Task { @MainActor [weak self] in if self?.isMatching == true { self?.matching = step } } }, learned: { known.add($0) })
            }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            isMatching = false
            if let found { similar = found; similarChosen = [] }
        }
    }
    func stopMatching() { matchTask?.cancel() }

    /// Ticks one, unless it is the last of its group that would stay.
    func tick(photo path: String, in group: SimilarPhotos.Group) {
        if similarChosen.remove(path) != nil { return }
        guard group.photos.contains(where: { $0.path == path }), group.photos.filter({ !similarChosen.contains($0.path) }).count > 1 else { NSSound.beep(); return }
        similarChosen.insert(path)
    }
    var pickedPhotos: [SimilarPhotos.Photo] { (similar ?? []).flatMap(\.photos).filter { similarChosen.contains($0.path) } }
    func reviewPhotos() {
        let picked = pickedPhotos
        ask(picked.count == 1 ? "Remove this picture?" : "Remove \(picked.count) pictures?", note: "These are your own files. At least one picture of every group stays, and Sift checks that again first.", items: picked.map { RemovalItem(path: $0.path, size: $0.size) })
    }
}

/// What was worked out so far, so that stopping loses nothing. Kept in memory only.
final class PhotosKnown: @unchecked Sendable {
    private let lock = NSLock(); private var held: [String: SimilarPhotos.Photo] = [:]
    var all: [String: SimilarPhotos.Photo] { lock.withLock { held } }
    func add(_ photo: SimilarPhotos.Photo) { lock.withLock { held[photo.path] = photo } }
    func clear() { lock.withLock { held = [:] } }
}

struct SimilarPage: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let folder = model.photoFolder { Text(tidy(folder)).lineLimit(1).truncationMode(.middle).help(folder) } else { Text("Only the folder you pick, and only on this Mac").foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 8)
                if model.isMatching { Button("Stop") { model.stopMatching() } }
                else {
                    if let folder = model.photoFolder { Button(model.similar == nil ? "Carry On" : "Compare Again") { model.comparePhotos(in: folder) }.fixedSize() }
                    Button(model.photoFolder == nil ? "Pick a Folder…" : "Another Folder…") { model.pickPhotoFolder() }.fixedSize()
                }
            }
            .strip(top: true)
            if model.isMatching { progress } else if let groups = model.similar, !groups.isEmpty { list(groups.filter { $0.photos.contains { model.matches($0.path) } }) }
            else {
                EmptyPage(model.similar != nil ? "No two look alike" : model.photoFolder != nil ? "Stopped" : "Find photos that look alike",
                          description: Text(model.similar != nil ? "Sift compared every picture in that folder." : model.photoFolder != nil ? "What was compared so far is kept until Sift closes." : "Bursts, retakes and small edits, side by side. Sift never opens your Photos library, never downloads anything, and ticks nothing for you.")).frame(maxHeight: .infinity)
            }
        }
    }

    private var progress: some View {
        let now = model.matching
        return VStack(spacing: 12) {
            Text(now.paused ?? "Comparing pictures").font(Theme.display(17))
            ProgressView(value: Double(now.done), total: Double(max(now.total, 1))).frame(width: 260)
            Text(now.total == 0 ? "Looking for pictures" : "\(now.done.formatted()) of \(now.total.formatted())").monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ groups: [SimilarPhotos.Group]) -> some View {
        VStack(spacing: 0) {
            List(groups) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(group.photos.count) pictures. \(group.reason).").foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) { LazyHStack(alignment: .top, spacing: 14) { ForEach(group.photos) { photo in card(photo, group) } }.padding(2) }.frame(height: 196)
                }
                .padding(.vertical, 6).plainRow()
            }
            .quietList()
            SelectionBar(count: model.similarChosen.count, size: model.pickedPhotos.reduce(0) { $0 + $1.size }, isBusy: model.isRemoving) { model.reviewPhotos() } extra: {
                Button("Clear") { model.similarChosen = [] }.disabled(model.similarChosen.isEmpty)
                if !model.similarChosen.isEmpty { AskButton { model.askAboutPhotos() }.fixedSize() }
            }
        }
    }

    private func card(_ photo: SimilarPhotos.Photo, _ group: SimilarPhotos.Group) -> some View {
        let goes = model.similarChosen.contains(photo.path), isLast = !goes && group.photos.filter { !model.similarChosen.contains($0.path) }.count == 1
        return Button { model.tick(photo: photo.path, in: group) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Thumb(path: photo.path, changed: photo.changed).frame(width: 168, height: 126).clipShape(RoundedRectangle(cornerRadius: 8)).opacity(goes ? 0.45 : 1)
                    .overlay(alignment: .topLeading) { Image(systemName: goes ? "arrow.down.circle.fill" : isLast ? "lock.circle.fill" : "circle").font(.title2).symbolRenderingMode(.palette).foregroundStyle(goes ? Color.black : .white, goes ? Theme.citron : .black.opacity(0.55)).padding(6) }
                Text(photo.name).lineLimit(1).truncationMode(.middle)
                Text("\(bytes(photo.size)), \(photo.width) × \(photo.height)").font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                Text(goes ? "Would go" : isLast ? "Always kept" : (photo.taken ?? photo.changed).formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 168, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: photo.path)) }; Button("Show in Finder") { Model.reveal(photo.path) } }
        .accessibilityLabel("\(photo.name), \(bytes(photo.size)), \(photo.width) by \(photo.height)").accessibilityValue(goes ? "Would go" : isLast ? "Always kept" : "Stays").accessibilityHint(isLast ? "At least one of a group stays" : "Changes whether it goes")
    }
}

/// A small picture, made to one side and forgotten when memory is needed.
private struct Thumb: View {
    let path: String, changed: Date
    @StateObject private var holder = Holder()
    private final class Holder: ObservableObject { @Published var image: CGImage? }
    private static let cache: NSCache<NSString, CGImage> = { let cache = NSCache<NSString, CGImage>(); cache.countLimit = 120; return cache }()
    var body: some View {
        ZStack { Rectangle().fill(.quaternary); if let image = holder.image { Image(decorative: image, scale: 2).resizable().scaledToFill() } }
            .task(id: path) {
                let key = "\(path)/\(changed.timeIntervalSince1970)" as NSString, path = path
                if let old = Self.cache.object(forKey: key) { holder.image = old; return }
                let made = await Task.detached(priority: .utility) { CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 400, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) } }.value
                guard !Task.isCancelled else { return }
                if let made { Self.cache.setObject(made, forKey: key) }
                holder.image = made
            }
    }
}
