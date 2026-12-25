import AtelierCore
import AtelierStudio
import AtelierUSD
import Foundation
import Observation

/// The iPhone and iPad app's state (decision 1467): the house, the room and layout shown, and its 3D scene. It reads
/// the house and never writes to it (`PhoneGuardTests`).
@MainActor
@Observable
public final class PhoneModel {
    public enum Phase: Equatable {
        case looking
        /// iCloud Drive is off, or no one is signed in.
        case noCloud
        /// iCloud holds no house, or has not listed it yet; the app keeps looking.
        case noHouse
        case ready
        case failed(String)
    }

    /// The plan or the room in 3D.
    public enum Look: String, CaseIterable, Sendable {
        case plan = "Plan"
        case room3D = "3D"
    }

    public enum Scene3D: Equatable {
        case none
        /// Models and images are arriving from iCloud: `done` of `total` are here.
        case fetching(done: Int, total: Int)
        case drawing
        case ready
        case failed(String)
    }

    public private(set) var phase = Phase.looking
    /// Every house found, by path.
    public private(set) var houses: [URL] = []
    /// The house chosen, shown or not yet.
    public private(set) var chosenHouse: URL?
    public private(set) var house: HouseIndex?
    /// The room selected in the list.
    public private(set) var selectedRoom: String?
    public private(set) var open: OpenRoom?
    /// Why the selected room cannot be shown; `nil` when it can.
    public private(set) var roomProblem: String?
    /// The open room's rug images that are on this device, for the plan.
    public private(set) var pictures: Set<URL> = []
    public private(set) var look = Look.plan
    public private(set) var scene3D = Scene3D.none
    /// The scene last exported, kept while a newer one is made.
    public private(set) var scene: RoomScene?

    @ObservationIgnored private let source: any HouseSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let sceneFolder: URL
    @ObservationIgnored private var started = false
    /// The layout asked for; `nil` follows the room's active one.
    @ObservationIgnored private var chosenVariant: String?
    @ObservationIgnored private var reloading: Task<Void, Never>?
    @ObservationIgnored private var reloadAgain = false
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var picturing: Task<Void, Never>?
    /// The paths of the house's files that are not on this device, as the last fetch left them.
    @ObservationIgnored private var absent: Set<String> = []
    /// The export under way and what it draws, `nil` while its files still arrive.
    @ObservationIgnored private var exporting: (room: OpenRoom, files: [Date?]?, task: Task<Void, Never>)?
    /// The newest export, canceled or not: the next waits for it, so only one is ever written at a time.
    @ObservationIgnored private var lastExport: Task<Void, Never>?
    /// What the current scene draws in full, with its files' versions; `nil` when something was missing or out of date.
    @ObservationIgnored private var drawn: (room: OpenRoom, files: [Date?])?
    /// The scene files written, oldest first. The view holds a scene in memory once it has loaded it, so the newest two
    /// are kept.
    @ObservationIgnored private var sceneFiles: [URL] = []

    private static let houseKey = "house"
    private static let roomKey = "room"

    /// `sceneFolder` is the app's own: it is emptied at the start.
    public init(source: any HouseSource, defaults: UserDefaults, sceneFolder: URL) {
        self.source = source
        self.defaults = defaults
        self.sceneFolder = sceneFolder
        try? FileManager.default.removeItem(at: sceneFolder)
    }

    // MARK: The house

    /// Finds and reads the house, and follows its changes. Asking again reads it again.
    public func start() async {
        if !started {
            started = true
            source.onChange = { [weak self] in self?.reload() }
        }
        reload()
        await settle()
    }

    /// Waits until nothing is being read or drawn.
    public func settle() async {
        while let task = reloading ?? opening ?? exporting?.task { await task.value }
    }

    /// Reads the house again. With the house shown, a change starts over at once, so an edit never waits for a slow file.
    /// Before that the reading under way goes on and one more follows, so that steady changes cannot keep it from ending.
    private func reload() {
        if reloading != nil, house == nil || house?.url != chosenHouse {
            reloadAgain = true
            return
        }
        reloading?.cancel()
        reloading = Task {
            repeat {
                reloadAgain = false
                await readHouse()
            } while reloadAgain && !Task.isCancelled
            if !Task.isCancelled { reloading = nil }
        }
    }

    private func readHouse() async {
        let found = await source.houses()
        guard !Task.isCancelled else { return }
        guard let found else {
            if house == nil { phase = .noCloud }
            return
        }
        houses = found
        let remembered = defaults.string(forKey: Self.houseKey)
        guard let url = found.first(where: { Self.name(of: $0) == remembered }) ?? found.first else {
            chosenHouse = nil
            house = nil
            closeRoom()
            phase = .noHouse
            return
        }
        chosenHouse = url
        // The JSON every plan needs is small, so all of it comes: each plan then opens offline. The house shows at once
        // with what is here, and again when more has come.
        let files = HouseIndex.needed(among: source.files(in: url), of: url)
        absent = Set(files.filter { !source.isHere($0) }.map(PathKey.of))
        let list = PathKey.of(url.appending(path: "house.json"))
        let showsNow = !absent.contains(list)
        // A newer file can land while the older one is read, before the fetch that would have counted it.
        let isSettled = files.allSatisfy(source.isCurrent)
        if showsNow {
            await read(url)
            guard !Task.isCancelled else { return }
        }
        let fetched = await source.fetch(files) { _ in }
        guard !Task.isCancelled, !showsNow || !isSettled || fetched.brought > 0 else { return }
        // A file deleted meanwhile is gone rather than absent.
        let listed = Set(source.files(in: url).map(PathKey.of))
        absent = Set(fetched.absent.map(PathKey.of)).intersection(listed)
        if absent.contains(list) {
            if house?.url != url { fail(NotArrived(what: "Your house")) }
            return
        }
        await read(url)
    }

    private func read(_ url: URL) async {
        let absent = absent
        let result = await Task.detached { Result { try HouseIndex.read(at: url, absent: absent) } }.value
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let index):
            if house?.url != url { closeRoom() }
            house = index
            phase = .ready
        case .failure(let error):
            // A house already shown stays: a read can land between two of iCloud's writes.
            if house?.url != url { fail(error) }
            return
        }
        if selectedRoom == nil, let last = defaults.string(forKey: Self.roomKey) { selectedRoom = last }
        if let selectedRoom, house?.rooms.contains(where: { $0.id == selectedRoom }) != true { closeRoom() }
        readRoom()
    }

    private func fail(_ error: any Error) {
        house = nil
        closeRoom()
        phase = .failed(String(describing: error))
    }

    public func chooseHouse(_ url: URL) {
        guard url != chosenHouse else { return }
        chosenHouse = url
        defaults.set(Self.name(of: url), forKey: Self.houseKey)
        reloading?.cancel()
        reloading = nil
        reload()
    }

    /// A house's path inside iCloud Drive's folder, which stays the same when the app is installed again.
    private static func name(of house: URL) -> String {
        let path = PathKey.of(house)
        return path.range(of: "/Documents/").map { String(path[$0.upperBound...]) } ?? path
    }

    // MARK: The room

    /// Opens a room at its active layout, or closes it.
    public func select(room slug: String?) {
        guard slug != selectedRoom else { return }
        closeRoom()
        selectedRoom = slug
        defaults.set(slug, forKey: Self.roomKey)
        readRoom()
    }

    public func select(variant: String) {
        guard let open, variant != open.variant else { return }
        chosenVariant = variant
        readRoom()
    }

    public func show(_ look: Look) {
        self.look = look
        if look == .room3D { drawScene() } else { stopDrawing() }
    }

    private func closeRoom() {
        opening?.cancel()
        opening = nil
        picturing?.cancel()
        pictures = []
        stopDrawing()
        selectedRoom = nil
        chosenVariant = nil
        open = nil
        roomProblem = nil
        scene = nil
        scene3D = .none
        drawn = nil
    }

    private func readRoom() {
        opening?.cancel()
        guard let house, let slug = selectedRoom else { return }
        let (variant, absent) = (chosenVariant, absent)
        opening = Task {
            let result = await Task.detached {
                Result { try OpenRoom.read(house: house.url, slug: slug, variant: variant, absent: absent) }
            }.value
            guard !Task.isCancelled else { return }
            opening = nil
            switch result {
            case .success(let read):
                roomProblem = nil
                open = read
                fetchPictures(of: read)
                if look == .room3D { drawScene() }
            case .failure(let error):
                if open?.slug != slug { roomProblem = String(describing: error) }
            }
        }
    }

    /// Brings the rugs' images, which the plan draws once they are here.
    private func fetchPictures(of open: OpenRoom) {
        picturing?.cancel()
        let files = open.rugFiles
        picturing = Task {
            let absent = files.isEmpty ? [] : await source.fetch(files) { _ in }.absent
            if !Task.isCancelled { pictures = Set(files).subtracting(absent) }
        }
    }

    // MARK: 3D

    private func stopDrawing() {
        exporting?.task.cancel()
        exporting = nil
        scene3D = .none
    }

    /// Fetches what the open layout draws and exports it, unless the scene shows it already.
    private func drawScene() {
        guard let open else { return }
        let files = open.drawnFiles
        let versions = files.map(source.version)
        if let exporting, exporting.room == open, exporting.files == nil || exporting.files == versions { return }
        stopDrawing()
        if let drawn, drawn.room == open, drawn.files == versions, files.allSatisfy(source.isCurrent) {
            scene3D = .ready
            return
        }
        let folder = sceneFolder
        let previous = lastExport
        scene3D = files.isEmpty ? .drawing : .fetching(done: 0, total: files.count)
        let task = Task {
            let fetched = await source.fetch(files) { done in
                if !Task.isCancelled { self.scene3D = .fetching(done: done, total: files.count) }
            }
            let versions = files.map(source.version)
            if !Task.isCancelled {
                exporting?.files = versions
                scene3D = .drawing
            }
            // Canceled or not, this ends after the export before it, so the next one waits for both.
            await previous?.value
            guard !Task.isCancelled else { return }
            let result = await Task.detached(executorPreference: USDWork.executor) {
                Result { try RoomScene.write(open, missing: fetched.absent, in: folder) }
            }.value
            guard !Task.isCancelled else {
                if case .success(let late) = result { try? FileManager.default.removeItem(at: late.file) }
                return
            }
            exporting = nil
            switch result {
            case .success(let made):
                sceneFiles.append(made.file)
                while sceneFiles.count > 2 { try? FileManager.default.removeItem(at: sceneFiles.removeFirst()) }
                scene = made
                // With files still to come, showing 3D again or the next change tries for them again.
                drawn = fetched.absent.isEmpty && fetched.outdated.isEmpty ? (open, versions) : nil
                scene3D = .ready
                // A newer version showed up while this one was being drawn.
                if drawn != nil, !files.allSatisfy(source.isCurrent) { drawScene() }
            case .failure(let error):
                scene3D = .failed(String(describing: error))
            }
        }
        exporting = (open, nil, task)
        lastExport = task
    }
}
