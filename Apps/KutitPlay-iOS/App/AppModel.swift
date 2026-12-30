import AuthenticationServices
import Foundation
import KutitAudio
import KutitAudioEngineIOS
import KutitCore
import Network
import Observation
import os

@MainActor
@Observable
final class AppModel {
    struct Folder: Identifiable {
        let id: String
        let name: String
        let isAvailable: Bool
        /// Where a folder of the Files app lives, to tell two of the same name apart.
        var place: String?
    }

    private(set) var library = LibraryIndex()
    private(set) var folders: [Folder] = []
    private(set) var playback = PlaybackSnapshot()
    private(set) var resolver = TrackResolver()
    /// Roots on the network that do not answer; their music is hidden until they do.
    private(set) var offline = Set(UserDefaults.standard.stringArray(forKey: AppModel.offlineKey) ?? [])
    /// Sources the user chose not to see in the library.
    private(set) var hiddenSources = Set(UserDefaults.standard.stringArray(forKey: AppModel.hiddenKey) ?? [])
    private(set) var links = SavedLink.load()
    private(set) var hiddenFolders = HiddenFolder.load()
    private(set) var favorites: [Track] = []
    private(set) var favoriteRefs: Set<TrackRef> = []
    private(set) var playlists: [Playlist] = []
    /// What each source being scanned is doing.
    private(set) var scans: [String: String] = [:]
    /// Sources whose last scan failed.
    private(set) var failedScans: Set<String> = []
    private(set) var importedFiles: [ImportedFile] = []
    /// Tracks each source has put into the library, shown or not.
    private(set) var trackCounts: [String: Int] = [:]
    private(set) var cloudStatus: String?
    /// A Drive folder opened from a pasted link.
    var linkedFolder: CloudItem?
    var message: String?
    let cloud = CloudAccounts()
    let speaker = SpeakerOutput()
    private let streams: CloudStreams

    let controller: PlaybackController
    let artwork = ArtworkStore(folder: .applicationSupportDirectory.appending(path: "Artwork"))

    static let documentsID = "documents"
    private static let offlineKey = "offlineRoots"
    private static let hiddenKey = "hiddenRoots"
    private let network = NWPathMonitor()
    private var checkingSources = false
    private var sourceCheckWanted = false
    private var documents: URL { .documentsDirectory }
    private var store: LibraryStore?
    private var media: SystemMediaControls?
    /// Resolved folders. Security-scoped access stays open while the app runs, for playback.
    private var urls: [String: URL] = [:]
    /// One task per source, so that a slow or stuck one holds up no other.
    private var scanTasks: [String: Task<Void, Never>] = [:]
    private var scanAgain: Set<String> = []
    private var lastScanReload = ContinuousClock.now
    /// Library tracks by record id, to show what has been learnt about a queued track.
    private var tracksByID: [UUID: Track] = [:]
    /// Cloud tracks on screen whose tags are wanted, newest last.
    private var wantedTags: [Track] = []
    private var triedTags: Set<UUID> = []
    private var readingTags = false
    /// The saved library and queue being brought back at launch.
    private var loading: Task<Void, Never>?
    /// Nil when user data cannot be read; nothing is then written over it.
    private var userData: UserDataStore?
    /// False until the saved queue is back in full, so a partial one never replaces it.
    private var canSaveQueue = false
    private var savedQueue: SavedQueue?

    init() {
        let streams = CloudStreams(cloud: cloud)
        self.streams = streams
        controller = PlaybackController(engine: RemoteIOEngine(open: { [streams] in try streams.decoder(for: $0) }))
        do {
            let opened = try LibraryStore.open(
                at: .applicationSupportDirectory.appending(path: "library.sqlite"))
            store = opened.store
            if opened.recovered {
                message = String(localized: "Thư viện bị hỏng và đã được giữ riêng. Hãy thêm lại các thư mục nhạc.")
            }
            try opened.store.save(LibraryRoot(id: Self.documentsID, name: "Trong app", bookmark: nil))
        } catch {
            message = String(localized: "Không mở được thư viện: \(error.localizedDescription)")
        }
        do {
            userData = try UserDataStore(at: .applicationSupportDirectory.appending(path: "userdata.sqlite"))
        } catch {
            message = String(localized: "Không đọc được playlist và mục yêu thích. Dữ liệu được giữ nguyên, không ghi đè. ")
                + error.localizedDescription
        }
        media = SystemMediaControls(model: self)
        speaker.changed = { [weak self] in self?.updateMedia() }
        Task { [weak self, controller] in
            for await snapshot in await controller.snapshots() {
                self?.playback = snapshot
                // Never both at once: playing here ends the speaker's turn.
                if snapshot.state == .playing { await self?.speaker.stop() }
                self?.updateMedia()
                if let track = snapshot.track {
                    self?.wantTags(for: track)
                    if snapshot.state == .playing { self?.readDownloaded(track) }
                }
                await self?.saveQueue()
            }
        }
        let loading = Task {
            resolveFolders()
            await reloadTracks()  // show the saved index before looking for changes
            await restoreQueue()
        }
        self.loading = loading
        Task {
            await loading.value
            if SpeakerOutput.lastWasCast { Cast.setUp(self) }
            Task { await speaker.reconnect() }
            await checkSources()
            await rescan()
        }
        // Leaving or joining a network is when a NAS goes or comes.
        network.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in await self?.checkSources() }
        }
        network.start(queue: .global(qos: .utility))
        Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if self?.playback.state == .playing { await self?.saveQueue() }
                // A server can be switched off while the network stays.
                ticks += 1
                if ticks % 6 == 0 { await self?.checkSources() }
            }
        }
    }

    /// Lock Screen and Control Center.
    private func updateMedia() {
        media?.update()
    }

    // MARK: - Queue

    private func restoreQueue() async {
        guard let userData else { return }
        do {
            guard let saved = try userData.savedQueue() else {
                canSaveQueue = true
                return
            }
            guard let restored = saved.restore(resolver) else { return }
            await controller.restore(restored.queue, seconds: restored.seconds)
            if restored.complete { canSaveQueue = true }
        } catch {
            canSaveQueue = true  // the unreadable copy has been set aside
            message = String(localized: "Không khôi phục được hàng đợi trước đó.")
        }
    }

    func saveQueue() async {
        guard canSaveQueue, let userData else { return }
        let point = await controller.resumePoint
        guard !point.queue.tracks.isEmpty else { return }
        var queue = SavedQueue(point.queue, seconds: 0, resolver: resolver)
        do {
            if queue == savedQueue {
                try userData.savePosition(point.seconds)
            } else {
                savedQueue = queue
                queue.seconds = point.seconds
                try userData.save(queue)
            }
        } catch {
            savedQueue = nil
            message = String(localized: "Không lưu được hàng đợi: \(error.localizedDescription)")
        }
    }

    /// Every playback command from the UI goes through here.
    func command(_ action: @escaping @Sendable (PlaybackController) async -> Void) {
        canSaveQueue = true
        Task {
            await action(controller)
            await saveQueue()
        }
    }

    // MARK: - Favourites and playlists

    private func reloadUserData() {
        guard let userData else { return }
        do {
            let all = try userData.favorites().compactMap(resolver.track)
            favoriteRefs = Set(all.map(\.ref))
            let visible = Set(library.tracks.map(\.ref))
            favorites = all.filter { visible.contains($0.ref) }
            playlists = try userData.playlists()
        } catch {
            message = String(localized: "Không đọc được playlist: \(error.localizedDescription)")
        }
    }

    private func changeUserData(_ change: (UserDataStore) throws -> Void) {
        guard let userData else {
            message = String(localized: "Dữ liệu người dùng đang không đọc được nên không thể thay đổi.")
            return
        }
        do { try change(userData) }
        catch { message = String(localized: "Không lưu được: \(error.localizedDescription)") }
        reloadUserData()
    }

    func toggleFavorite(_ track: Track) {
        let on = !favoriteRefs.contains(track.ref)
        changeUserData { try $0.setFavorite(resolver.stored(track), on) }
    }

    func createPlaylist(_ name: String, with tracks: [Track] = []) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        changeUserData {
            let id = try $0.createPlaylist(name: name)
            try $0.append(tracks.map(resolver.stored), to: id)
        }
    }

    func add(_ track: Track, to playlist: String) {
        changeUserData { try $0.append([resolver.stored(track)], to: playlist) }
    }

    func rename(playlist: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        changeUserData { try $0.renamePlaylist(playlist, to: name) }
    }

    func delete(playlist: String) {
        changeUserData { try $0.deletePlaylist(playlist) }
    }

    func setEntries(_ entries: [PlaylistEntry], of playlist: String) {
        changeUserData { try $0.setEntries(entries.map(\.id), of: playlist) }
    }

    // MARK: - Folders

    private func resolveFolders() {
        guard let store else { return }
        do {
            folders = try store.roots().map { root in
                if urls[root.id] == nil { urls[root.id] = resolve(root) }
                // The imported files' folder is stored under its first name; it is shown under a clearer one.
                let name = root.id == Self.documentsID ? String(localized: "File đã nhập") : root.name
                let path = root.bookmark == nil ? nil : urls[root.id]?.path
                let place = path.map {
                    $0.contains("Mobile Documents") ? "iCloud Drive" : String(localized: "Trên thiết bị")
                }
                return Folder(id: root.id, name: name, isAvailable: urls[root.id] != nil, place: place)
            }
        } catch {
            message = String(localized: "Không đọc được danh sách thư mục: \(error.localizedDescription)")
        }
    }

    private func resolve(_ root: LibraryRoot) -> URL? {
        if let cloud = root.cloud { return CloudTrackURL.base(cloud.provider, rootID: root.id) }
        if root.media != nil { return MediaTrackURL.base(rootID: root.id) }
        guard let bookmark = root.bookmark else { return documents }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return nil }
        if stale, let fresh = try? url.bookmarkData() {
            try? store?.save(LibraryRoot(id: root.id, name: root.name, bookmark: fresh))
        }
        return url
    }

    /// Indexes a folder where it is; nothing is copied.
    func addFolder(_ url: URL) {
        guard let store else { return }
        guard url.startAccessingSecurityScopedResource() else {
            message = String(localized: "Không được phép đọc thư mục này.")
            return
        }
        // Resolved: the same folder can be named with and without "/private".
        let path = url.resolvingSymlinksInPath().path
        let overlaps = (urls.values.filter(\.isFileURL) + [documents]).contains {
            let other = $0.resolvingSymlinksInPath().path
            return path == other || path.hasPrefix(other + "/") || other.hasPrefix(path + "/")
        }
        guard !overlaps else {
            url.stopAccessingSecurityScopedResource()
            message = String(localized: "Thư mục này trùng với một thư mục đã có.")
            return
        }
        do {
            let root = LibraryRoot(name: url.lastPathComponent, bookmark: try url.bookmarkData())
            try store.save(root)
            urls[root.id] = url
            resolveFolders()
            scan(root.id)
        } catch {
            url.stopAccessingSecurityScopedResource()
            message = String(localized: "Không thêm được thư mục: \(error.localizedDescription)")
        }
    }

    func removeFolder(_ id: String) {
        guard id != Self.documentsID, let store else { return }
        scanTasks[id]?.cancel()
        scanAgain.remove(id)
        failedScans.remove(id)
        do {
            try store.remove(rootID: id)
            urls.removeValue(forKey: id)?.stopAccessingSecurityScopedResource()
        } catch {
            message = String(localized: "Không gỡ được thư mục: \(error.localizedDescription)")
        }
        resolveFolders()
        Task { await reloadTracks() }
    }

    // MARK: - Library

    /// The name a root's folders are hidden under. "Shared with me" has a fixed one, so that
    /// what is hidden while browsing is also hidden in the library.
    private func hidingSource(_ root: LibraryRoot) -> String {
        root.cloud?.folderID == CloudAPI.sharedWithMeID ? CloudAPI.sharedWithMeID : root.id
    }

    /// What is hidden directly inside one folder of a root.
    func hidden(in path: String, rootID: String) -> [HiddenFolder] {
        guard let root = (try? store?.roots())?.first(where: { $0.id == rootID }) else { return [] }
        let prefix = HiddenPaths.key(source: hidingSource(root), path: path.isEmpty ? "" : path + "/")
        return hiddenFolders.filter { $0.key.hasPrefix(prefix) && !$0.key.dropFirst(prefix.count).contains("/") }
    }

    func hide(_ name: String, at path: String, rootID: String) {
        guard let root = (try? store?.roots())?.first(where: { $0.id == rootID }) else { return }
        hide(HiddenFolder(key: HiddenPaths.key(source: hidingSource(root), path: path), name: name))
    }

    func hide(_ folder: HiddenFolder) {
        guard !hiddenFolders.contains(where: { $0.key == folder.key }) else { return }
        hiddenFolders.append(folder)
        HiddenFolder.store(hiddenFolders)
        Task { await reloadTracks() }
    }

    func unhide(_ folder: HiddenFolder) {
        hiddenFolders.removeAll { $0.key == folder.key }
        HiddenFolder.store(hiddenFolders)
        Task { await reloadTracks() }
    }

    /// Reads the whole file a second time, off the main thread and apart from playback.
    func spectrogram(of track: Track) async throws -> Spectrogram? {
        let url = latest(track).url
        let streams = streams
        let stop = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try Spectrogram.measure(streams.decoder(for: url)) { stop.withLock { $0 } }
                    })
                }
            }
        } onCancel: {
            stop.withLock { $0 = true }
        }
    }

    func setShown(_ shown: Bool, source id: String) {
        if shown { hiddenSources.remove(id) } else { hiddenSources.insert(id) }
        UserDefaults.standard.set(Array(hiddenSources), forKey: Self.hiddenKey)
        Task { await reloadTracks() }
    }

    /// Asks each folder on a server or a share whether it is still there.
    func checkSources() async {
        sourceCheckWanted = true
        guard !checkingSources, let store else { return }
        checkingSources = true
        defer { checkingSources = false }
        while sourceCheckWanted {
            sourceCheckWanted = false
            resolveFolders()  // a share that was away at launch may resolve now
            let roots = ((try? store.roots()) ?? []).filter { $0.cloud == nil && $0.id != Self.documentsID }
            let urls = urls
            let gone = await withTaskGroup(of: String?.self) { group in
                for root in roots {
                    group.addTask {
                        let answers: Bool
                        if let media = root.media {
                            answers = await SourceProbe.server(media) { try await URLSession.shared.data(for: $0).0 }
                        } else if let url = urls[root.id] {
                            answers = await SourceProbe.folder(url)
                        } else {
                            answers = false
                        }
                        return answers ? nil : root.id
                    }
                }
                var gone: Set<String> = []
                for await id in group { if let id { gone.insert(id) } }
                return gone
            }
            if gone != offline {
                offline = gone
                UserDefaults.standard.set(Array(gone), forKey: Self.offlineKey)
                await reloadTracks()
            }
        }
    }

    var scanStatus: String? {
        let active = folders.compactMap { scans[$0.id] }
        guard let first = active.first else { return nil }
        return active.count > 1 ? "\(first) (+\(active.count - 1))" : first
    }

    /// Scans every source. Cloud and server folders are listed only when asked, or when they have
    /// nothing yet: it needs the network and a sign-in.
    func rescan(includingCloud: Bool = false) async {
        guard let store else { return }
        // What has come back within reach is scanned too.
        if includingCloud { await checkSources() }
        resolveFolders()
        let remote = Set(((try? store.roots()) ?? []).filter { $0.cloud != nil || $0.media != nil }.map(\.id))
        for folder in folders {
            if remote.contains(folder.id) && !includingCloud
                && (try? store.tracks(in: [folder.id: documents]).isEmpty) != true { continue }
            if offline.contains(folder.id) { continue }
            scan(folder.id)
        }
    }

    /// Scans one source. Asked again while it runs, it goes round once more afterwards.
    func scan(_ id: String) {
        guard scanTasks[id] == nil else {
            scanAgain.insert(id)
            return
        }
        scanTasks[id] = Task {
            repeat {
                scanAgain.remove(id)
                await performScan(id)
            } while scanAgain.contains(id) && !Task.isCancelled
            scanTasks[id] = nil
            scans[id] = nil
        }
    }

    private func performScan(_ id: String) async {
        guard let store else { return }
        resolveFolders()
        if offline.contains(id) { await checkSources() }
        guard !offline.contains(id), let folder = folders.first(where: { $0.id == id }),
              let root = (try? store.roots())?.first(where: { $0.id == id }) else { return }
        let name = folder.name
        failedScans.remove(id)
        guard let url = urls[id] else {
            failedScans.insert(id)
            message = String(localized: "Không quét được: \(name)")
            return
        }
        scans[id] = String(localized: "Đang quét \(name)…")
        if root.cloud != nil { triedTags = [] }
        let progress: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.scans[id] != nil, total > 0 || done > 0 else { return }
                self.scans[id] = total > 0 ? String(localized: "Đang quét \(name): \(done)/\(total)")
                    : String(localized: "Đang quét \(name): \(done) bài")
                // A long scan shows what it has found now and then.
                if self.lastScanReload.duration(to: .now) > .seconds(5) {
                    self.lastScanReload = .now
                    await self.reloadTracks()
                }
            }
        }
        do {
            if let cloudFolder = root.cloud {
                let scanner = CloudScanner(store: store, artwork: artwork,
                                           access: streams.access(cloudFolder.provider))
                let unread = try await scanner.scan(rootID: id, folder: cloudFolder, progress: progress).unreadFolders
                if unread > 0 { message = String(localized: "Bỏ qua \(unread) thư mục không mở được.") }
            } else if let mediaFolder = root.media {
                let server = MediaServer(name: name, control: mediaFolder.control)
                let scanner = MediaScanner(store: store, artwork: artwork, access: CloudStreams.access(server))
                _ = try await scanner.scan(rootID: id, folder: mediaFolder, progress: progress)
            } else {
                let scanner = LibraryScanner(store: store, artwork: artwork)
                _ = try await scanner.scan(rootID: id, folder: url, progress: progress)
            }
        } catch {
            // A folder removed while it was being scanned is not a failure.
            if urls[id] != nil && !Task.isCancelled {
                failedScans.insert(id)
                message = String(localized: "Không quét được: \(name)")
            }
        }
        await reloadTracks()
    }

    private func reloadTracks() async {
        guard let store else { return }
        let folders = urls
        let hidden = offline.union(hiddenSources)
        let paths = HiddenPaths(hiddenFolders.map(\.key))
        let sources = Dictionary(uniqueKeysWithValues: ((try? store.roots()) ?? []).map { ($0.id, hidingSource($0)) })
        // Stored names: saved playlists and favourites are found again by them.
        let names = Dictionary(uniqueKeysWithValues: ((try? store.roots()) ?? []).map { ($0.id, $0.name) })
        do {
            (library, resolver, trackCounts) = try await Task.detached {
                let tracks = try store.tracks(in: folders)
                // Playlists, favourites and the queue keep knowing the hidden tracks.
                return (LibraryIndex(tracks: tracks.filter {
                            !hidden.contains($0.ref.rootID)
                                && !paths.hides(source: sources[$0.ref.rootID] ?? $0.ref.rootID, path: $0.ref.path)
                        }),
                        TrackResolver(tracks: tracks, folderNames: names),
                        tracks.reduce(into: [String: Int]()) { $0[$1.ref.rootID, default: 0] += 1 })
            }.value
            tracksByID = Dictionary(library.tracks.map { ($0.id, $0) }) { first, _ in first }
            reloadUserData()
            updateMedia()
        } catch {
            message = String(localized: "Không đọc được thư viện: \(error.localizedDescription)")
        }
    }

    /// A music file the app keeps a copy of.
    struct ImportedFile: Identifiable {
        let url: URL
        /// Its path under Documents.
        let name: String
        let size: Int
        var id: URL { url }
    }

    func refreshImportedFiles() {
        let walker = FileManager.default.enumerator(at: documents, includingPropertiesForKeys: [.fileSizeKey],
                                                    options: [.skipsHiddenFiles, .producesRelativePathURLs])
        importedFiles = (walker?.allObjects as? [URL] ?? []).filter { isAudio($0.lastPathComponent) }
            .map { ImportedFile(url: $0.absoluteURL, name: $0.relativePath,
                                size: (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Deletes the app's own copy. What it was imported from is not touched.
    func delete(_ file: ImportedFile) {
        do { try FileManager.default.removeItem(at: file.url) }
        catch { message = String(localized: "Không xoá được: \(error.localizedDescription)") }
        refreshImportedFiles()
        scan(Self.documentsID)
    }

    /// Copies picked files into Documents. Existing files are never overwritten.
    func importFiles(_ sources: [URL]) {
        let documents = documents
        Task {
            let failed = await Task.detached { () -> [String] in
                var failed: [String] = []
                for source in sources {
                    let scoped = source.startAccessingSecurityScopedResource()
                    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                    let target = documents.appending(path: source.lastPathComponent)
                    if FileManager.default.fileExists(atPath: target.path) {
                        failed.append(String(localized: "\(source.lastPathComponent) (đã có file cùng tên)"))
                        continue
                    }
                    do { try Self.coordinatedCopy(source, to: target) }
                    catch { failed.append(source.lastPathComponent) }
                }
                return failed
            }.value
            let copied = sources.count - failed.count
            if !failed.isEmpty { message = String(localized: "Không nhập được: \(failed.joined(separator: ", "))") }
            else if copied > 0 {
                message = String(localized: "Đã nhập \(copied) file. Xem ở Thư mục → File đã nhập.")
            }
            refreshImportedFiles()
            scan(Self.documentsID)
        }
    }

    /// A music file handed over by another app, such as Files: it is kept like an imported one, and played.
    func open(_ url: URL) {
        guard url.isFileURL, isAudio(url.lastPathComponent) else { return }
        let documents = documents
        Task {
            await loading?.value  // or the restored queue would take the place of this file
            let file: URL
            do {
                file = try await Task.detached { try Self.keep(url, in: documents) }.value
            } catch {
                message = String(localized: "Không nhập được: \(url.lastPathComponent)")
                return
            }
            refreshImportedFiles()
            scan(Self.documentsID)
            await scanTasks[Self.documentsID]?.value
            let path = file.resolvingSymlinksInPath().path
            let track = library.tracks.first {
                $0.ref.rootID == Self.documentsID && $0.url.resolvingSymlinksInPath().path == path
            }
            // Not in the library when imported files are hidden from it.
            let playing = track ?? Track(url: file)
            play(playing, in: [playing])
        }
    }

    /// The app's own copy of `source`: the file itself if it is already here, or one imported earlier.
    /// Existing files are never overwritten.
    private nonisolated static func keep(_ source: URL, in documents: URL) throws -> URL {
        if source.resolvingSymlinksInPath().path.hasPrefix(documents.resolvingSymlinksInPath().path + "/") {
            return source
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let name = source.lastPathComponent as NSString
        var target = documents.appending(path: name as String)
        var number = 1
        while FileManager.default.fileExists(atPath: target.path) {
            if FileManager.default.contentsEqual(atPath: source.path, andPath: target.path) { return target }
            number += 1
            target = documents.appending(path: "\(name.deletingPathExtension) \(number).\(name.pathExtension)")
        }
        try coordinatedCopy(source, to: target)
        return target
    }

    /// A coordinated read makes a cloud provider fetch the file before it is copied.
    private nonisolated static func coordinatedCopy(_ source: URL, to target: URL) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(readingItemAt: source, error: &coordinationError) { readable in
            result = Result { try FileManager.default.copyItem(at: readable, to: target) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    // MARK: - Cloud

    func signIn(_ provider: CloudProvider) {
        Task {
            do { try await cloud.signIn(provider) }
            catch ASWebAuthenticationSessionError.canceledLogin {}
            catch { message = error.localizedDescription }
        }
    }

    func saveCloud(_ credentials: CloudCredentials, for provider: CloudProvider) -> Bool {
        do {
            try cloud.save(credentials, for: provider)
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    /// Streams `file`, with the other audio files of the list as the queue.
    func playCloud(_ file: CloudItem, among files: [CloudItem], from provider: CloudProvider) {
        let tracks = files.map { item in
            streams.track(fileName: item.fileName) { [cloud] in try await cloud.contentRequest(provider, item) }
        }
        guard let index = files.firstIndex(of: file) else { return }
        command { await $0.start(tracks, at: index) }
    }

    /// Streams songs of a media server on the local network.
    func playMedia(_ item: MediaItem, among items: [MediaItem]) {
        let tracks = items.compactMap { song -> Track? in
            guard let url = song.url else { return nil }
            var metadata = TrackMetadata()
            (metadata.title, metadata.artist, metadata.album) = (song.title, song.artist, song.album)
            (metadata.trackNumber, metadata.duration) = (song.trackNumber, song.duration)
            let name = song.title.replacingOccurrences(of: "/", with: "-") + "." + song.fileExtension
            return streams.track(fileName: name, metadata: metadata) { URLRequest(url: url) }
        }
        guard let index = items.firstIndex(of: item), tracks.indices.contains(index) else { return }
        command { await $0.start(tracks, at: index) }
    }

    /// Hands the queue to a speaker, starting with the current track, and stops playing here.
    func playOnSpeaker(_ renderer: MediaRenderer) {
        Task {
            let current = await controller.snapshot
            var songs: [RendererSong] = []
            var sent: [Track] = []
            var start: Int?
            // For what the speaker cannot fetch by itself: this device hands it over.
            let server = PhoneServer()
            var host = PhoneServer.wifiAddress()
            if host != nil, (try? await server.start()) == nil { host = nil }
            var served = false
            for (position, queued) in await controller.upcoming.enumerated() {
                let track = latest(queued)
                let fileName = track.url.pathExtension.isEmpty ? track.ref.path : track.url.lastPathComponent
                var address = await streams.speakerURL(track.url, secure: Cast.isCast(renderer))
                if address == nil, let host, let read = streams.reader(for: track.url) {
                    address = await server.add(fileName: (fileName as NSString).lastPathComponent,
                                               host: host, read: read)
                    served = served || address != nil
                }
                guard let url = address else { continue }
                if position == current.queuePosition { start = songs.count }
                songs.append(RendererSong(url: url, title: track.title, artist: track.metadata.artist,
                                          fileExtension: (fileName as NSString).pathExtension,
                                          duration: track.metadata.duration))
                sent.append(track)
            }
            if !served || start == nil { await server.stop() }
            guard let start else {
                message = host == nil ? String(localized: "Cần kết nối Wi-Fi để phát ra loa.")
                    : String(localized: "Mở một bài trước, rồi chọn loa.")
                // Nothing to send: do not leave the device connected and silent.
                if Cast.isCast(renderer) { Cast.end() }
                return
            }
            await controller.pause()
            await speaker.start(on: renderer, songs: songs, tracks: sent, at: start, server: served ? server : nil)
        }
    }

    /// Keeps a media server's folder in the library, from what the server says about its songs.
    func addToLibrary(folder: String, named name: String, of server: MediaServer) {
        guard let store else { return }
        let added = MediaFolder(control: server.control, folderID: folder)
        do {
            if try store.roots().contains(where: { $0.media == added }) {
                message = String(localized: "Thư mục này đã có trong thư viện. Đang quét lại.")
            } else {
                let title = name == server.name ? name : "\(name) (\(server.name))"
                try store.save(LibraryRoot(name: title, bookmark: nil, media: added))
                message = String(localized: "Đang thêm vào thư viện. Giữ app mở đến khi quét xong.")
            }
        } catch {
            message = String(localized: "Không thêm được thư mục: \(error.localizedDescription)")
            return
        }
        resolveFolders()
        if let root = (try? store.roots())?.first(where: { $0.media == added }) { scan(root.id) }
    }

    /// Keeps a cloud folder in the library: its tags and covers are read, its audio stays in the cloud.
    func addToLibrary(_ folder: CloudItem, from provider: CloudProvider) {
        guard let store else { return }
        let added = CloudFolder(provider: provider, folderID: folder.id, resourceKey: folder.resourceKey)
        do {
            if try store.roots().contains(where: { $0.cloud?.provider == provider && $0.cloud?.folderID == folder.id }) {
                message = String(localized: "Thư mục này đã có trong thư viện. Đang quét lại.")
            } else {
                let name = folder.name == provider.name ? provider.name : "\(folder.name) (\(provider.name))"
                try store.save(LibraryRoot(name: name, bookmark: nil, cloud: added))
                message = String(localized: "Đang liệt kê thư mục. Tên bài, ảnh bìa được đọc dần khi bạn xem hoặc phát.")
            }
        } catch {
            message = String(localized: "Không thêm được thư mục: \(error.localizedDescription)")
            return
        }
        resolveFolders()
        if let root = (try? store.roots())?.first(where: {
            $0.cloud?.provider == provider && $0.cloud?.folderID == folder.id
        }) { scan(root.id) }
    }

    // MARK: - Saved links

    /// Keeps a link, with the name of what it points to. Nil when it is not a usable link.
    @discardableResult func saveLink(_ text: String) async -> SavedLink? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let saved = links.first(where: { $0.url == text }) { return saved }
        let folder = RemoteLink.driveFolder(from: text)
        guard let address = folder == nil ? try? RemoteLink.downloadURL(from: text) : URL(string: text) else {
            message = String(localized: "Link không hợp lệ. Cần link bắt đầu bằng https://")
            return nil
        }
        cloudStatus = String(localized: "Đang mở link…")
        defer { cloudStatus = nil }
        let drive = folder ?? RemoteLink.driveFile(from: text)
        var name: String?
        if let drive { name = try? await cloud.name(ofDriveFile: drive) }
        if name == nil && folder == nil { name = (try? await CloudStreams.fileName(of: address)) ?? nil }
        if folder == nil, name.map(isAudio) != true {
            message = String(localized: "Link không trả về file nhạc phát được. Kiểm tra quyền chia sẻ, hoặc đăng nhập Google Drive nếu file chỉ chia sẻ riêng cho bạn.")
            return nil
        }
        let link = SavedLink(url: text, name: name ?? String(localized: "Thư mục Google Drive"),
                             driveID: drive?.id, resourceKey: drive?.resourceKey, isFolder: folder != nil)
        links.append(link)
        SavedLink.store(links)
        return link
    }

    /// Forgets a link, and takes what it brought into the library out again.
    func removeLink(_ link: SavedLink) {
        links.removeAll { $0.id == link.id }
        SavedLink.store(links)
        let roots = (try? store?.roots()) ?? []
        if link.isFolder {
            if let root = roots.first(where: { $0.cloud?.provider == .googleDrive && $0.cloud?.folderID == link.driveID }) {
                removeFolder(root.id)
            }
        } else if link.inLibrary, let root = roots.first(where: { $0.cloud?.folderID == CloudAPI.savedLinksID }) {
            if links.contains(where: \.inLibrary) { scan(root.id) }
            else { removeFolder(root.id) }
        }
    }

    func isInLibrary(_ link: SavedLink) -> Bool {
        let cloudRoots = ((try? store?.roots()) ?? []).compactMap(\.cloud).filter { $0.provider == .googleDrive }
        if link.isFolder { return cloudRoots.contains { $0.folderID == link.driveID } }
        return link.inLibrary && cloudRoots.contains { $0.folderID == CloudAPI.savedLinksID }
    }

    /// Reading a Drive file or folder into the library goes through the Drive API.
    func addToLibrary(_ link: SavedLink) {
        guard let store, let id = link.driveID else { return }
        guard cloud.signedIn.contains(.googleDrive) || cloud.credentials[.googleDrive]?.apiKey.isEmpty == false else {
            message = String(localized: "Thêm link vào thư viện cần đăng nhập Google Drive hoặc API key.")
            return
        }
        if link.isFolder {
            addToLibrary(CloudItem(id: id, name: link.name, isFolder: true, resourceKey: link.resourceKey),
                         from: .googleDrive)
            // The list of links shows what is in the library.
            links = SavedLink.load()
            return
        }
        guard let index = links.firstIndex(where: { $0.id == link.id }) else { return }
        links[index].inLibrary = true
        SavedLink.store(links)
        do {
            if try !store.roots().contains(where: { $0.cloud?.folderID == CloudAPI.savedLinksID }) {
                try store.save(LibraryRoot(name: String(localized: "Link đã lưu"), bookmark: nil,
                                           cloud: CloudFolder(provider: .googleDrive, folderID: CloudAPI.savedLinksID)))
            }
        } catch {
            message = String(localized: "Không thêm được thư mục: \(error.localizedDescription)")
            return
        }
        message = String(localized: "Đang thêm vào thư viện. Giữ app mở đến khi quét xong.")
        resolveFolders()
        if let root = (try? store.roots())?.first(where: { $0.cloud?.folderID == CloudAPI.savedLinksID }) {
            scan(root.id)
        }
    }

    /// The library's current knowledge of a track; a queued copy may predate its tags.
    func latest(_ track: Track) -> Track { tracksByID[track.id] ?? track }

    var nowPlaying: Track? { playback.track.map(latest) }

    /// Called for tracks that are shown or played. Cloud tracks get their tags read then.
    func wantTags(for track: Track) {
        let track = latest(track)
        guard track.metadata.sampleRate == nil, CloudTrackURL.parse(track.url) != nil,
              !triedTags.contains(track.id) else { return }
        wantedTags.removeAll { $0.id == track.id }
        wantedTags.append(track)
        guard !readingTags else { return }
        readingTags = true
        Task { await readWantedTags() }
    }

    /// A file from the Files app that was listed before it was downloaded now has its tags
    /// within reach: scan again to read them.
    private func readDownloaded(_ track: Track) {
        let track = latest(track)
        guard track.url.isFileURL, track.metadata.sampleRate == nil, triedTags.insert(track.id).inserted
        else { return }
        scan(track.ref.rootID)
    }

    /// One file at a time, the most recently shown first.
    private func readWantedTags() async {
        defer { readingTags = false }
        guard let store else { return }
        var unread = 0
        var lastReload = ContinuousClock.now
        while let track = wantedTags.popLast() {
            triedTags.insert(track.id)
            guard let (provider, _) = CloudTrackURL.parse(track.url) else { continue }
            let scanner = CloudScanner(store: store, artwork: artwork, access: streams.access(provider))
            if await scanner.readTags(rootID: track.ref.rootID, path: track.ref.path) { unread += 1 }
            // Not after every file: each reload regroups the whole library.
            if unread > 0 && (wantedTags.isEmpty || lastReload.duration(to: .now) > .seconds(3)) {
                await reloadTracks()
                unread = 0
                lastReload = .now
            }
        }
    }

    /// Plays a pasted link: a Drive folder is opened, a file starts streaming.
    func openLink(_ text: String) {
        if let folder = RemoteLink.driveFolder(from: text) {
            linkedFolder = folder
            return
        }
        let url: URL
        do {
            url = try RemoteLink.downloadURL(from: text)
        } catch {
            message = String(localized: "Link không hợp lệ. Cần link bắt đầu bằng https://")
            return
        }
        cloudStatus = String(localized: "Đang mở link…")
        Task {
            defer { cloudStatus = nil }
            do {
                // Signed in or with an API key, Drive's own API also opens files shared with the user.
                if var file = RemoteLink.driveFile(from: text),
                   let name = try? await cloud.name(ofDriveFile: file) {
                    file = CloudItem(id: file.id, name: name, isFolder: false, resourceKey: file.resourceKey)
                    guard isAudio(name) else { message = String(localized: "Link này không phải file nhạc."); return }
                    playCloud(file, among: [file], from: .googleDrive)
                    return
                }
                guard let name = try await CloudStreams.fileName(of: url), isAudio(name) else {
                    message = String(localized: "Link không trả về file nhạc phát được. Kiểm tra quyền chia sẻ, hoặc đăng nhập Google Drive nếu file chỉ chia sẻ riêng cho bạn.")
                    return
                }
                let track = streams.track(fileName: CloudItem(id: "", name: name, isFolder: false).fileName) {
                    URLRequest(url: url)
                }
                command { await $0.start([track], at: 0) }
            } catch {
                message = String(localized: "Không mở được link: \(error.localizedDescription)")
            }
        }
    }

    func isAudio(_ name: String) -> Bool {
        LibraryScanner.audioExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// A cover the user picked for these library tracks; nil goes back to the files' own.
    func setCover(_ artwork: String?, for tracks: [Track]) {
        do {
            try store?.setCover(artwork, for: tracks.map(\.ref))
        } catch {
            message = String(localized: "Không lưu được: \(error.localizedDescription)")
        }
        Task { await reloadTracks() }
    }

    /// The list the track was chosen from becomes the queue.
    func play(_ track: Track, in list: [Track]) {
        if let index = list.firstIndex(of: track) { play(at: index, in: list) }
    }

    func play(at index: Int, in list: [Track]) {
        guard list.indices.contains(index), list[index].isReadable else {
            message = String(localized: "Không đọc được file này.")
            return
        }
        let playable = list.filter(\.isReadable)
        let start = list[..<index].filter(\.isReadable).count
        command { await $0.start(playable, at: start) }
    }
}
