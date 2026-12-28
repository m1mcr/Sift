import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Finds pictures that look nearly the same, in one folder you pick, entirely on this Mac.
/// It never opens a Photos library, never downloads, and never decides which one is better.
public enum SimilarPhotos {
    public struct Photo: Identifiable, Equatable, Sendable {
        public let path: String, size: Int64, changed: Date, taken: Date?, width: Int, height: Int
        /// What Vision makes of it, and its average colour.
        let look: [Float], colour: SIMD3<Float>
        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
        public init(path: String, size: Int64, changed: Date, taken: Date?, width: Int, height: Int, look: [Float], colour: SIMD3<Float>) { self.path = path; self.size = size; self.changed = changed; self.taken = taken; self.width = width; self.height = height; self.look = look; self.colour = colour }
    }
    public struct Group: Identifiable, Equatable, Sendable {
        public var photos: [Photo], reason: String
        public var id: String { photos.first?.path ?? "" }
        public init(photos: [Photo], reason: String) { self.photos = photos; self.reason = reason }
    }
    public struct Progress: Sendable { public var done = 0, total = 0, paused: String?; public init() {} }

    static let kinds: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "webp"]
    static let libraries: Set<String> = ["photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary"]
    /// Measured on pictures and altered copies of them: crops, tilts and light changes are mostly below, other pictures well above.
    static let near: Float = 0.45, nearInTime: Float = 0.55, sameColour: Float = 0.14

    /// Why a folder can't be looked through, or nil.
    public static func refusal(_ folder: String) -> String? {
        let parts = (folder as NSString).resolvingSymlinksInPath.split(separator: "/").map { ($0 as NSString).pathExtension.lowercased() }
        return parts.contains(where: libraries.contains) ? "That is a photo library. Only its own app should change what is inside." : nil
    }

    static func files(in folder: String, access: ScanAccess, limit: Int = 20_000) -> [(path: String, size: Int64, changed: Date)] {
        guard refusal(folder) == nil, !access.skips(folder), let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [(String, Int64, Date)] = []
        for case let url as URL in walk {
            if Task.isCancelled || found.count >= limit { break }
            // A library is skipped by its name too, in case it is only a plain folder here.
            if libraries.contains(url.pathExtension.lowercased()) || access.skips(url.path) { walk.skipDescendants(); continue }
            guard kinds.contains(url.pathExtension.lowercased()), let now = state(url.path) else { continue }
            found.append((url.path, now.size, now.changed))
        }
        return found
    }
    /// Only ordinary files that are really here: not links, and not ones that only exist in the cloud.
    private static func state(_ path: String) -> (size: Int64, changed: Date)? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 20_000, info.st_flags & DiskWalker.datalessFlag == 0 else { return nil }
        return (Int64(info.st_blocks) * 512, Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
    }

    static func read(_ path: String, size: Int64, changed: Date) -> Photo? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 360, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
            let request = VNGenerateImageFeaturePrintRequest()
            guard (try? VNImageRequestHandler(cgImage: small).perform([request])) != nil, let print = request.results?.first, print.elementType == .float else { return nil }
            let look = print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            guard !look.isEmpty, look.allSatisfy(\.isFinite) else { return nil }
            var pixel = [UInt8](repeating: 0, count: 4)
            CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(small, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:], exif = about[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let form = DateFormatter(); form.locale = Locale(identifier: "en_US_POSIX"); form.dateFormat = "yyyy:MM:dd HH:mm:ss"
            return Photo(path: path, size: size, changed: changed, taken: (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(form.date), width: about[kCGImagePropertyPixelWidth] as? Int ?? small.width, height: about[kCGImagePropertyPixelHeight] as? Int ?? small.height,
                         look: look, colour: SIMD3(Float(pixel[0]), Float(pixel[1]), Float(pixel[2])) / 255)
        }
    }

    static func distance(_ a: Photo, _ b: Photo) -> Float {
        guard a.look.count == b.look.count, !a.look.isEmpty else { return .infinity }
        return vDSP.distanceSquared(a.look, b.look).squareRoot()
    }
    static func isAlike(_ a: Photo, _ b: Photo) -> Bool {
        let off = a.colour - b.colour, apart = (off * off).sum().squareRoot()
        guard apart < sameColour * 1.7 else { return false }
        let isQuick = a.taken.flatMap { x in b.taken.map { abs(x.timeIntervalSince($0)) <= 10 } } ?? false
        return distance(a, b) < (isQuick ? nearInTime : near)
    }

    /// Each picture is compared with the first of every group, never with the last one added, so a group can't drift from one scene to another.
    public static func group(_ photos: [Photo]) -> [Group] {
        var groups: [[Photo]] = []
        for photo in photos.sorted(by: { ($0.taken ?? $0.changed, $0.path) < ($1.taken ?? $1.changed, $1.path) }) {
            if Task.isCancelled { return [] }
            if let at = groups.indices.reversed().first(where: { isAlike(groups[$0][0], photo) }) { groups[at].append(photo) } else { groups.append([photo]) }
        }
        return groups.filter { $0.count > 1 }.map { all in Group(photos: all, reason: reason(all)) }.sorted { $0.photos.reduce(0) { $0 + $1.size } > $1.photos.reduce(0) { $0 + $1.size } }
    }
    static func reason(_ all: [Photo]) -> String {
        let far = all.dropFirst().map { distance(all[0], $0) }.max() ?? 0, look = far < 0.2 ? "Almost the same picture" : "Look much alike"
        let times = all.compactMap(\.taken)
        guard times.count == all.count, let first = times.min(), let last = times.max() else { return look }
        let gap = last.timeIntervalSince(first)
        return look + (gap < 1 ? ", taken in the same second" : gap <= 120 ? ", taken within \(Int(gap.rounded(.up))) seconds" : Calendar.current.isDate(first, inSameDayAs: last) ? ", taken on the same day" : ", taken on different days")
    }

    /// `pause` gives a reason to wait, such as a low battery. `known` is what an earlier, stopped search already worked out.
    public static func scan(_ folder: String, access: ScanAccess, known: [String: Photo] = [:], pause: @Sendable () -> String?, progress: @Sendable (Progress) -> Void, learned: @Sendable (Photo) -> Void) async -> [Group]? {
        let all = files(in: folder, access: access)
        var photos: [Photo] = [], now = Progress(); now.total = all.count; progress(now)
        for file in all {
            while let why = pause() {
                if now.paused != why { now.paused = why; progress(now) }
                if (try? await Task.sleep(for: .seconds(2))) == nil { return nil }
            }
            if Task.isCancelled { return nil }
            now.paused = nil
            if let old = known[file.path], old.size == file.size, old.changed == file.changed { photos.append(old) }
            else if let photo = read(file.path, size: file.size, changed: file.changed) { photos.append(photo); learned(photo) }
            now.done += 1
            if now.done % 10 == 0 || now.done == now.total { progress(now) }
        }
        let groups = group(photos)
        return Task.isCancelled ? nil : groups
    }

    /// Right before anything moves: each one must be as it was, and at least one of its group that isn't going must still be here.
    public static func confirm(_ going: Set<String>, in groups: [Group]) -> (safe: [RemovalItem], refused: [(path: String, reason: String)]) {
        var safe: [RemovalItem] = [], refused: [(path: String, reason: String)] = []
        func isSame(_ photo: Photo) -> Bool { state(photo.path).map { $0.size == photo.size && $0.changed == photo.changed } ?? false }
        for group in groups {
            let picked = group.photos.filter { going.contains($0.path) }
            guard !picked.isEmpty else { continue }
            let hasOther = group.photos.contains { !going.contains($0.path) && isSame($0) }
            for photo in picked {
                if !hasOther { refused.append((photo.path, "No other picture of this group is left")) }
                else if !isSame(photo) { refused.append((photo.path, "It changed since you looked")) }
                else { safe.append(RemovalItem(path: photo.path, size: photo.size)) }
            }
        }
        return (safe, refused)
    }
}
