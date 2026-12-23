import AtelierCore
import AtelierStudio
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
    public private(set) var house: HouseIndex?
    /// The room selected in the list.
    public private(set) var selectedRoom: String?
    public private(set) var open: OpenRoom?
    /// Why the selected room cannot be shown; `nil` when it can.
    public private(set) var roomProblem: String?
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
    /// The export under way and what it draws.
    @ObservationIgnored private var exporting: (room: OpenRoom, task: Task<Void, Never>)?
    /// What the current scene draws in full; `nil` when something it needs had not arrived.
    @ObservationIgnored private var drawn: OpenRoom?
    @ObservationIgnored private var previousFile: URL?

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

    /// Reads the house again; a change that lands meanwhile reads it once more.
    private func reload() {
        guard reloading == nil else {
            reloadAgain = true
            return
        }
        reloading = Task {
            repeat {
                reloadAgain = false
                await readHouse()
            } while reloadAgain
            reloading = nil
        }
    }

    private func readHouse() async {
        guard let found = await source.houses() else {
            if house == nil { phase = .noCloud }
            return
        }
        houses = found
        let remembered = defaults.string(forKey: Self.houseKey)
        guard let url = found.first(where: { $0.lastPathComponent == remembered }) ?? found.first else {
            house = nil
            closeRoom()
            phase = .noHouse
            return
        }
        // Every contract in the house is under a megabyte together, so all of it comes: each plan then opens offline.
        let files = source.files(in: url).filter { $0.pathExtension == "json" }
        _ = await source.fetch(files) { _ in }
        do {
            let index = try await Task.detached { try HouseIndex.read(at: url) }.value
            if house?.url != url { closeRoom() }
            house = index
            phase = .ready
        } catch {
            // A house already shown stays: a read can land between two of iCloud's writes.
            if house?.url != url { phase = .failed(String(describing: error)) }
            return
        }
        if selectedRoom == nil, let last = defaults.string(forKey: Self.roomKey) { selectedRoom = last }
        if let selectedRoom, house?.rooms.contains(where: { $0.id == selectedRoom }) != true { closeRoom() }
        readRoom()
    }

    public func chooseHouse(_ url: URL) {
        guard url != house?.url else { return }
        defaults.set(url.lastPathComponent, forKey: Self.houseKey)
        reload()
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
        let variant = chosenVariant
        opening = Task {
            let result = await Task.detached {
                Result { try OpenRoom.read(house: house.url, slug: slug, variant: variant) }
            }.value
            guard !Task.isCancelled else { return }
            opening = nil
            switch result {
            case .success(let read):
                roomProblem = nil
                open = read
                if look == .room3D { drawScene() }
            case .failure(let error):
                if open?.slug != slug { roomProblem = String(describing: error) }
            }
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
        if open == exporting?.room { return }
        stopDrawing()
        guard open != drawn else {
            scene3D = .ready
            return
        }
        let files = open.drawnFiles
        let folder = sceneFolder
        scene3D = files.isEmpty ? .drawing : .fetching(done: 0, total: files.count)
        let task = Task {
            let missing = await source.fetch(files) { done in
                if !Task.isCancelled { self.scene3D = .fetching(done: done, total: files.count) }
            }
            guard !Task.isCancelled else { return }
            scene3D = .drawing
            let result = await Task.detached {
                Result { try RoomScene.write(open, missing: missing, in: folder) }
            }.value
            guard !Task.isCancelled else {
                if case .success(let late) = result { try? FileManager.default.removeItem(at: late.file) }
                return
            }
            exporting = nil
            switch result {
            case .success(let made):
                // The view holds the scene in memory once it has loaded it, so only the newest two files are kept.
                if let previousFile { try? FileManager.default.removeItem(at: previousFile) }
                previousFile = scene?.file
                scene = made
                // With files still to come, showing 3D again or the next change tries for them again.
                drawn = missing.isEmpty ? open : nil
                scene3D = .ready
            case .failure(let error):
                scene3D = .failed(String(describing: error))
            }
        }
        exporting = (open, task)
    }
}
