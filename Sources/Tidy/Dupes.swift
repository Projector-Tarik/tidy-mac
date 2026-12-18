// Murr — поиск дубликатов фото: в обычных папках и в медиатеке «Фото».
import Foundation
import AppKit
import CryptoKit
import ImageIO
import Photos

enum DupeKind { case exact, similar }

struct DupeItem: Identifiable, Hashable {
    var id: String          // путь к файлу или localIdentifier фото в медиатеке
    var name: String
    var detail: String      // папка или дата съёмки
    var sizeKB: Int
    var pixels: Int         // ширина × высота
    var dims: String        // «4032×3024»
    var date: Double
    var isAsset: Bool
    var favorite = false
}

struct DupeGroup: Identifiable {
    var kind: DupeKind
    var items: [DupeItem]   // первый — лучший, его советуем оставить
    var id: String { items.first?.id ?? "" }
    var extraKB: Int { items.dropFirst().reduce(0) { $0 + $1.sizeKB } }
}

enum Dupes {
    static let exts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp",
                                    "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"]
    static var folders: [String] { ["Pictures", "Desktop", "Downloads", "Documents"].map { HOME + "/" + $0 } }
    static let skipDirs: Set<String> = ["node_modules", "DerivedData", "Library", "build", "Pods"]
    static let maxFiles = 40_000
    /// Насколько картинки могут отличаться (из 64 бит отпечатка), чтобы считаться похожими.
    static let similarBits = 3

    // MARK: отпечатки

    /// Разностный хеш (dHash): уменьшаем до 9×8 в серых тонах и сравниваем соседние точки.
    static func dHash(_ img: CGImage) -> UInt64? {
        let w = 9, h = 8
        var px = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var v: UInt64 = 0
        for y in 0..<h { for x in 0..<8 { v <<= 1; if px[y * w + x] > px[y * w + x + 1] { v |= 1 } } }
        return v
    }

    /// Однотонные картинки (почти пустой отпечаток) не сравниваем: иначе все белые скриншоты «похожи».
    static func flat(_ h: UInt64) -> Bool { h.nonzeroBitCount < 4 || h.nonzeroBitCount > 60 }

    static func thumb(_ path: String, max: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func pixelSize(_ path: String) -> (Int, Int) {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return (0, 0) }
        return ((p[kCGImagePropertyPixelWidth] as? Int) ?? 0, (p[kCGImagePropertyPixelHeight] as? Int) ?? 0)
    }

    static func sha(_ path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var h = SHA256()
        while true {
            let chunk: Data = autoreleasepool { fh.readData(ofLength: 1 << 20) }
            if chunk.isEmpty { break }
            h.update(data: chunk)
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// pmap кусками, чтобы между кусками показывать прогресс.
    static func chunked<R>(_ n: Int, _ label: (Int) -> String, _ progress: (String) -> Void, _ f: (Int) -> R) -> [R] {
        var out: [R] = []
        out.reserveCapacity(n)
        var i = 0
        while i < n {
            progress(label(i))
            let part = Array(i..<min(i + 400, n))
            out += pmap(part) { k in autoreleasepool { f(k) } }
            i += 400
        }
        return out
    }

    /// Жадная группировка по близости отпечатков.
    static func cluster(_ hashes: [UInt64?], _ aspect: [Double], _ skip: Set<Int>) -> [[Int]] {
        var used = skip
        var groups: [[Int]] = []
        let n = hashes.count
        for i in 0..<n {
            guard !used.contains(i), let a = hashes[i], !flat(a) else { continue }
            var g = [i]
            for j in (i + 1)..<max(i + 1, n) where !used.contains(j) {
                guard let b = hashes[j], (a ^ b).nonzeroBitCount <= similarBits, abs(aspect[i] - aspect[j]) < 0.04 else { continue }
                g.append(j)
            }
            if g.count > 1 { groups.append(g); used.formUnion(g) }
        }
        return groups
    }

    // MARK: папки

    static func scanFolders(progress: @escaping (String) -> Void) -> [DupeGroup] {
        let fm = FileManager.default
        var files: [(path: String, size: Int, mtime: Double)] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        progress("Ищу фото в папках Изображения, Рабочий стол, Загрузки, Документы…")
        outer: for root in folders where isDir(root) {
            guard let en = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in en {
                guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isDirectory == true {
                    if skipDirs.contains(u.lastPathComponent) { en.skipDescendants() }
                    continue
                }
                guard v.isRegularFile == true, exts.contains(u.pathExtension.lowercased()) else { continue }
                let size = v.fileSize ?? 0
                guard size >= 10_000 else { continue }
                files.append((u.path, size, v.contentModificationDate?.timeIntervalSince1970 ?? 0))
                if files.count % 1000 == 0 { progress("Нашёл фото: \(files.count)…") }
                if files.count >= maxFiles { break outer }
            }
        }
        let n = files.count
        if n < 2 { return [] }

        func item(_ i: Int, _ px: (Int, Int)) -> DupeItem {
            let f = files[i]
            let folder = dirName(f.path)
            return DupeItem(id: f.path, name: baseName(f.path),
                            detail: folder.hasPrefix(HOME) ? "~" + folder.dropFirst(HOME.count) : folder,
                            sizeKB: f.size / 1024, pixels: px.0 * px.1, dims: px.0 > 0 ? "\(px.0)×\(px.1)" : "",
                            date: f.mtime, isAsset: false)
        }
        /// Какую копию оставить: из «Изображений» лучше, чем из «Загрузок»; потом самую старую; потом с коротким путём.
        func rank(_ p: String) -> Int {
            if p.hasPrefix(HOME + "/Pictures") { return 0 }
            if p.hasPrefix(HOME + "/Documents") { return 1 }
            if p.hasPrefix(HOME + "/Desktop") { return 2 }
            return 3
        }

        // 1) точные копии: одинаковый размер, потом одинаковое содержимое (SHA-256)
        var bySize: [Int: [Int]] = [:]
        for (i, f) in files.enumerated() { bySize[f.size, default: []].append(i) }
        let cand = bySize.values.filter { $0.count > 1 }.flatMap { $0 }
        let sums = chunked(cand.count, { "Проверяю точные копии: \($0) из \(cand.count)…" }, progress) { k in sha(files[cand[k]].path) }
        var bySum: [String: [Int]] = [:]
        for (k, i) in cand.enumerated() { if let s = sums[k] { bySum[s, default: []].append(i) } }
        var groups: [DupeGroup] = []
        var copies = Set<Int>()
        for idx in bySum.values where idx.count > 1 {
            let sorted = idx.sorted { a, b in
                let ra = rank(files[a].path), rb = rank(files[b].path)
                if ra != rb { return ra < rb }
                if files[a].mtime != files[b].mtime { return files[a].mtime < files[b].mtime }
                return files[a].path.count < files[b].path.count
            }
            let px = pixelSize(files[sorted[0]].path)
            groups.append(DupeGroup(kind: .exact, items: sorted.map { item($0, px) }))
            copies.formUnion(sorted.dropFirst())
        }

        // 2) похожие: сравниваем уменьшенные картинки
        let copiesFixed = copies
        let info = chunked(n, { "Сравниваю картинки: \($0) из \(n)…" }, progress) { i -> (UInt64?, Double, (Int, Int)) in
            if copiesFixed.contains(i) { return (nil, 0, (0, 0)) }
            let px = pixelSize(files[i].path)
            guard let t = thumb(files[i].path, max: 64) else { return (nil, 0, px) }
            return (dHash(t), Double(t.width) / Double(max(1, t.height)), px)
        }
        progress("Собираю похожие в группы…")
        for g in cluster(info.map { $0.0 }, info.map { $0.1 }, copies) {
            let sorted = g.sorted { a, b in
                let pa = info[a].2.0 * info[a].2.1, pb = info[b].2.0 * info[b].2.1
                if pa != pb { return pa > pb }
                if files[a].size != files[b].size { return files[a].size > files[b].size }
                return rank(files[a].path) < rank(files[b].path)
            }
            groups.append(DupeGroup(kind: .similar, items: sorted.map { item($0, info[$0].2) }))
        }
        // найденные файлы разрешаем удалять: Scanner.remove берёт в Корзину только пути из результатов сканирования
        for g in groups { for it in g.items { Scanner.allow(it.id, it.sizeKB) } }
        return groups.sorted { ($0.kind == .exact ? 0 : 1, -$0.extraKB) < ($1.kind == .exact ? 0 : 1, -$1.extraKB) }
    }

    // MARK: медиатека «Фото»

    static func photosStatus() -> PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }

    static func photosAuth() async -> Bool {
        let s = photosStatus()
        if s == .authorized { return true }
        if s != .notDetermined { return false }
        let n: PHAuthorizationStatus = await withCheckedContinuation { c in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { c.resume(returning: $0) }
        }
        return n == .authorized
    }

    static func fileInfo(_ a: PHAsset) -> (String, Int) {
        let res = PHAssetResource.assetResources(for: a)
        let main = res.first { $0.type == .photo || $0.type == .fullSizePhoto } ?? res.first
        let size = (main?.value(forKey: "fileSize") as? Int64).map { Int($0) } ?? 0
        return (main?.originalFilename ?? "Фото", size / 1024)
    }

    static func scanPhotos(progress: @escaping (String) -> Void) -> [DupeGroup] {
        progress("Открываю медиатеку «Фото»…")
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let res = PHAsset.fetchAssets(with: .image, options: opts)
        var assets: [PHAsset] = []
        assets.reserveCapacity(res.count)
        res.enumerateObjects { a, _, _ in assets.append(a) }
        let n = assets.count
        if n < 2 { return [] }
        let mgr = PHImageManager.default()
        let ro = PHImageRequestOptions()
        ro.isSynchronous = true
        ro.deliveryMode = .fastFormat
        ro.resizeMode = .fast
        ro.isNetworkAccessAllowed = false   // фото, которые лежат только в iCloud, не скачиваем
        let hashes: [UInt64?] = chunked(n, { "Сравниваю фото: \($0) из \(n)…" }, progress) { i in
            var h: UInt64?
            mgr.requestImage(for: assets[i], targetSize: CGSize(width: 64, height: 64), contentMode: .aspectFit, options: ro) { img, _ in
                if let cg = img?.cgImage(forProposedRect: nil, context: nil, hints: nil) { h = dHash(cg) }
            }
            return h
        }
        let aspect = assets.map { Double($0.pixelWidth) / Double(max(1, $0.pixelHeight)) }
        progress("Собираю похожие в группы…")
        let df = DateFormatter()
        df.locale = Locale(identifier: "ru_RU")
        df.dateFormat = "d MMM yyyy, HH:mm"
        var groups: [DupeGroup] = []
        for g in cluster(hashes, aspect, []) {
            let items: [DupeItem] = g.map { i in
                let a = assets[i]
                let (name, kb) = fileInfo(a)
                let d = a.creationDate ?? Date(timeIntervalSince1970: 0)
                return DupeItem(id: a.localIdentifier, name: name, detail: df.string(from: d) + (a.isFavorite ? " · ★ избранное" : ""),
                                sizeKB: kb, pixels: a.pixelWidth * a.pixelHeight, dims: "\(a.pixelWidth)×\(a.pixelHeight)",
                                date: d.timeIntervalSince1970, isAsset: true, favorite: a.isFavorite)
            }
            let sorted = items.sorted { a, b in
                if a.favorite != b.favorite { return a.favorite }
                if a.pixels != b.pixels { return a.pixels > b.pixels }
                if a.sizeKB != b.sizeKB { return a.sizeKB > b.sizeKB }
                return a.date < b.date
            }
            // «точная копия»: тот же отпечаток, тот же размер в точках и то же время съёмки
            let first = g[0]
            let exact = g.allSatisfy { i in
                hashes[i] == hashes[first] && assets[i].pixelWidth == assets[first].pixelWidth && assets[i].pixelHeight == assets[first].pixelHeight
                    && abs((assets[i].creationDate?.timeIntervalSince1970 ?? 0) - (assets[first].creationDate?.timeIntervalSince1970 ?? 0)) < 2
            }
            groups.append(DupeGroup(kind: exact ? .exact : .similar, items: sorted))
        }
        return groups.sorted { ($0.kind == .exact ? 0 : 1, -$0.extraKB) < ($1.kind == .exact ? 0 : 1, -$1.extraKB) }
    }

    /// Удалить из медиатеки. macOS сама спросит подтверждение; фото попадут в «Недавно удалённые» (30 дней).
    static func deleteAssets(_ ids: [String], done: @escaping (Bool, String?) -> Void) {
        let res = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.deleteAssets(res) }) { ok, err in
            DispatchQueue.main.async { done(ok, err?.localizedDescription) }
        }
    }

    // MARK: превью для списка

    static func preview(_ it: DupeItem) async -> NSImage? {
        if it.isAsset {
            guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [it.id], options: nil).firstObject else { return nil }
            let ro = PHImageRequestOptions()
            ro.deliveryMode = .highQualityFormat
            ro.resizeMode = .fast
            ro.isNetworkAccessAllowed = true
            return await withCheckedContinuation { c in
                PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 240, height: 240), contentMode: .aspectFill, options: ro) { img, _ in
                    c.resume(returning: img)
                }
            }
        }
        let p = it.id
        return await bg { thumb(p, max: 240).map { NSImage(cgImage: $0, size: .zero) } }
    }

    static func openPhotosPrivacy() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") { NSWorkspace.shared.open(u) }
    }
}

/// Состояние раздела живёт отдельно от окна: результаты не пропадают при переходе между разделами.
@MainActor
final class DupesStore: ObservableObject {
    static let shared = DupesStore()
    @Published var mode = "files"                 // files / photos
    @Published var results: [String: [DupeGroup]] = [:]
    @Published var busy = false
    @Published var progress = ""
    @Published var sel: Set<String> = []
    @Published var photosDenied = false

    var groups: [DupeGroup]? { results[mode] }

    func scan() {
        guard !busy else { return }
        let mode = self.mode
        busy = true
        progress = "Начинаю…"
        results[mode] = nil
        sel = []
        Task {
            if mode == "photos" {
                let ok = await Dupes.photosAuth()
                photosDenied = !ok
                if !ok { busy = false; return }
            }
            let report: (String) -> Void = { s in Task { @MainActor in DupesStore.shared.progress = s } }
            let g = await bg { mode == "photos" ? Dupes.scanPhotos(progress: report) : Dupes.scanFolders(progress: report) }
            results[mode] = g
            if self.mode == mode { selectExact() }
            busy = false
        }
    }

    /// Отметить все лишние точные копии (лучшая копия в группе остаётся).
    func selectExact() {
        sel = Set((groups ?? []).filter { $0.kind == .exact }.flatMap { $0.items.dropFirst().map { $0.id } })
    }

    /// Убрать удалённое из результатов; группы, где осталась одна картинка, исчезают.
    func drop(_ ids: Set<String>, mode: String) {
        guard let gs = results[mode] else { return }
        results[mode] = gs.compactMap { g in
            let left = g.items.filter { !ids.contains($0.id) }
            return left.count > 1 ? DupeGroup(kind: g.kind, items: left) : nil
        }
        sel.subtract(ids)
    }
}
