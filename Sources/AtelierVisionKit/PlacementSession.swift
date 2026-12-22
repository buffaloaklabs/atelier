import AtelierCore
import Foundation

/// A piece's pose as the owner's pinches gave it, and when.
public struct TouchReading: Sendable, Equatable {
    public var geometry: TouchGeometry
    public var method: TouchMethod
    /// The size it was computed for; a piece resized since then has to be read again.
    public var size: ItemSize
    public var at: Date

    public init(geometry: TouchGeometry, method: TouchMethod, size: ItemSize, at: Date) {
        self.geometry = geometry
        self.method = method
        self.size = size
        self.at = at
    }
}

/// The placement mode's state (decisions 1300 and 1301): which piece is active, what the pinches read, how close each
/// reading is, and which pieces the owner has placed or skipped.
///
/// Everything is in the room's frame, a point's `y` its height above the floor. A piece is placed when the owner says
/// so, never by a reading alone, and nothing here changes the layout.
public struct PlacementSession: Sendable, Equatable {
    public enum ItemState: Sendable, Equatable { case toPlace, placed, skipped }

    public private(set) var room: Room
    /// In `PlacementOrder`'s order.
    public private(set) var targets: [PlacementTarget]
    /// The piece being worked on, placed or skipped ones included when the owner chose one; nil once none is to place.
    public private(set) var activeItemID: String?
    public private(set) var records: [String: PlacementRecord]
    public private(set) var readings: [String: TouchReading]
    /// Each reading's grade against its target as it is now.
    public private(set) var grades: [String: PlacementGrade]
    /// Pieces that were placed and that an edit from the Mac made to place again, until the owner settles them.
    public private(set) var sentBack: Set<String>
    /// Pieces that were placed by a measurement taken before the room was aligned again, until they are measured again
    /// or the owner settles them (decision 1301).
    public private(set) var alignedAgain: Set<String>
    public private(set) var isMeasuring: Bool
    /// The points taken so far while measuring.
    public private(set) var pinches: [SIMD3<Double>]
    /// How the active piece is read; `.twoCorners` when there is none.
    public private(set) var method: TouchMethod
    /// The corners to pinch, for `.twoCorners`; nil otherwise.
    public private(set) var pair: CornerPair?
    /// Why the last pinches were refused, until a reading succeeds or measuring starts or stops.
    public private(set) var touchError: TouchError?

    /// The pieces the owner said are round, read by `.across`.
    private var roundItemIDs: Set<String>

    /// Records of items that are not targets, or that hang on a wall now and did not then (or the reverse), are
    /// dropped. A measured record gives its reading back, and each is held against the layout as `update` holds it.
    ///
    /// `alignedAgain` says that the room was aligned again since `records` were made. Their measured poses are then in
    /// a frame that has moved in the world: a piece placed by one goes back to be placed, and a piece placed anyway or
    /// skipped keeps its record without the pose.
    public init(
        layout: Layout, room: Room, snaps: [SnappedWall], records: [PlacementRecord], alignedAgain: Bool = false
    ) {
        self.room = room
        targets = Self.orderedTargets(layout: layout, room: room, snaps: snaps)
        self.records = [:]
        readings = [:]
        grades = [:]
        sentBack = []
        self.alignedAgain = []
        isMeasuring = false
        pinches = []
        method = .twoCorners
        roundItemIDs = []
        for var record in records {
            guard let target = target(record.itemID),
                (record.designed.tiltDegrees == nil) == (target.designed.tiltDegrees == nil)
            else { continue }
            if alignedAgain {
                if record.status == .placed, !record.anyway {
                    self.alignedAgain.insert(record.itemID)
                    continue
                }
                record.measured = nil
                record.source = .none
                record.precision = 0
            }
            self.records[record.itemID] = record
            restoreReading(from: record, target: target)
        }
        holdRecords()
        regrade()
        activateNext()
    }

    /// A scene of the same room, or the walls seen changed.
    ///
    /// Pieces that are gone, resized or mounted another way lose their readings and records, each other record is held
    /// against the new design (decision 1301), and the readings are graded again. An active piece that is gone gives
    /// way to the next to place, and so does a placed one when the design changed; the walls seen changing alone leaves
    /// a placed piece the owner chose active, so it can still be undone.
    public mutating func update(layout: Layout, room: Room, snaps: [SnappedWall]) {
        let earlier = targets
        self.room = room
        targets = Self.orderedTargets(layout: layout, room: room, snaps: snaps)
        for old in earlier {
            if let new = target(old.itemID), new.placementClass == old.placementClass,
                Self.sameSize(new.size, old.size),
                readings[old.itemID].map({ Self.sameSize(new.size, $0.size) }) ?? true
            {
                continue
            }
            forget(old.itemID)
        }
        holdRecords()
        regrade()

        let designChanged = earlier.map(Self.withoutGhost) != targets.map(Self.withoutGhost)
        guard let active = activeItemID, target(active) != nil, !(designChanged && state(of: active) == .placed)
        else {
            activateNext()
            return
        }
        let asked = (method, pair)
        refreshMethod()
        // A corner already pinched is not one of the new pair's.
        if asked != (method, pair) { pinches = [] }
    }

    public func target(_ itemID: String) -> PlacementTarget? {
        targets.first { $0.itemID == itemID }
    }

    public func state(of itemID: String) -> ItemState {
        switch records[itemID]?.status {
        case .placed: .placed
        case .skipped: .skipped
        case nil: .toPlace
        }
    }

    public var placedCount: Int {
        records.values.count { $0.status == .placed }
    }

    /// What is left to do from the item's reading to its target, a wall piece's slide taken along its wall while
    /// the reading is on that wall; nil with no reading.
    public func error(for itemID: String) -> PlacementError? {
        guard let target = target(itemID), let reading = readings[itemID] else { return nil }
        return Self.error(of: reading.geometry.pose, against: target)
    }

    // MARK: The owner's actions

    /// Makes a piece active, whatever its state; ignored while measuring.
    public mutating func activate(_ itemID: String) {
        guard !isMeasuring, target(itemID) != nil else { return }
        setActive(itemID)
    }

    /// Reads the active piece and its twins by two pinches across, or by their corners again; ignored for a piece that
    /// may not be round. Pinches already taken are dropped when the method changes.
    public mutating func setRound(_ round: Bool) {
        guard let active = activeItemID, let target = target(active), CornerRegistration.mayBeRound(target) else {
            return
        }
        for twin in targets where twin.groupID == target.groupID {
            if round { roundItemIDs.insert(twin.itemID) } else { roundItemIDs.remove(twin.itemID) }
        }
        let earlier = method
        refreshMethod()
        if method != earlier { pinches = [] }
    }

    /// Starts taking the active piece's pinches. Its last reading stays until the new one is complete.
    public mutating func measure() {
        guard activeItemID != nil else { return }
        stopMeasuring()
        isMeasuring = true
    }

    public mutating func cancelMeasuring() {
        stopMeasuring()
    }

    /// One pinch, in the room's frame; ignored unless measuring. The last one the method takes completes the reading,
    /// or is refused with `touchError`, and then the pinches start over.
    public mutating func pinched(_ point: SIMD3<Double>, at time: Date) {
        guard isMeasuring, let active = activeItemID, let target = target(active) else { return }
        pinches.append(point)
        guard pinches.count >= method.pinchCount else { return }
        do {
            let geometry = try self.geometry(against: target)
            let reading = TouchReading(geometry: geometry, method: method, size: target.size, at: time)
            assign(reading, readFor: target)
            stopMeasuring()
        } catch {
            touchError = error as? TouchError ?? .notFinite
            pinches = []
        }
    }

    /// The owner says the active piece is in its place, with a reading or without one.
    public mutating func confirm(at time: Date) {
        settle(.placed, at: time)
    }

    /// The owner leaves the active piece out.
    public mutating func skip(at time: Date) {
        settle(.skipped, at: time)
    }

    /// Takes back a placement or a skip and makes the piece active; its reading stays.
    public mutating func unplace(_ itemID: String) {
        guard target(itemID) != nil, records.removeValue(forKey: itemID) != nil else { return }
        setActive(itemID)
    }

    // MARK: Active piece

    private mutating func setActive(_ itemID: String?) {
        if itemID != activeItemID { stopMeasuring() }
        activeItemID = itemID
        refreshMethod()
    }

    /// The first piece in order that is to place, so a twin left behind comes before the pieces after its group.
    private mutating func activateNext() {
        setActive(targets.first { state(of: $0.itemID) == .toPlace }?.itemID)
    }

    private mutating func stopMeasuring() {
        isMeasuring = false
        pinches = []
        touchError = nil
    }

    private mutating func refreshMethod() {
        guard let active = activeItemID, let target = target(active) else {
            method = .twoCorners
            pair = nil
            return
        }
        method = CornerRegistration.method(for: target)
        if roundItemIDs.contains(active), CornerRegistration.mayBeRound(target) { method = .across }
        pair = method == .twoCorners ? CornerRegistration.pair(for: target, among: targets, in: room) : nil
    }

    private mutating func settle(_ status: PlacementRecord.Status, at time: Date) {
        guard let active = activeItemID, let target = target(active) else { return }
        let reading = readings[active]
        records[active] = PlacementRecord(
            itemID: active, status: status, confirmedBy: .owner, measured: reading?.geometry.pose,
            source: reading == nil ? .none : .touch,
            precision: reading == nil ? 0 : PlacementConstants.touchPrecision, at: time, designed: target.designed,
            anyway: grades[active] != .placed)
        sentBack.remove(active)
        alignedAgain.remove(active)
        stopMeasuring()
        activateNext()
    }

    // MARK: Readings

    /// What the pinches give, read against `target`.
    private func geometry(against target: PlacementTarget) throws -> TouchGeometry {
        if method == .diagonal { return try WallRegistration.pose(from: pinches, target: target) }
        return try CornerRegistration.pose(
            from: pinches.map { Vec2(x: $0.x, z: $0.z) }, method: method,
            pair: pair ?? CornerPair(first: 0, second: 1), target: target)
    }

    /// Gives a new reading to the active piece, or, when twins are to place too, shares it and their readings out among
    /// the twins' targets by the least total slide and makes the target it lands on active.
    ///
    /// Only twins of the active piece's own class and size take part, and on a wall only those on its wall, since a
    /// reading holds for those alone. Wall pieces are compared in the wall's plane, so frames hung one above the other
    /// are told apart. The active piece comes first, so it keeps the reading on a tie.
    private mutating func assign(_ reading: TouchReading, readFor active: PlacementTarget) {
        let twins = targets.filter {
            $0.itemID != active.itemID && $0.groupID == active.groupID && state(of: $0.itemID) == .toPlace
                && $0.placementClass == active.placementClass && Self.sameSize($0.size, active.size)
                && (active.placementClass != .wall || $0.wallID == active.wallID)
        }
        guard state(of: active.itemID) == .toPlace, !twins.isEmpty else {
            give(reading, to: active.itemID)
            return
        }
        let face = WallPieceFace(target: active)
        func place(_ pose: PlacementPose) -> Vec2 {
            guard active.placementClass == .wall else { return pose.center }
            return Vec2(x: (pose.center - face.origin).dot(face.viewerRight), z: pose.elevation ?? 0)
        }
        let others = twins.compactMap { twin in readings[twin.itemID].map { (from: twin.itemID, reading: $0) } }
        let taken = [(from: active.itemID, reading: reading)] + others
        let assigned = TwinAssignment.assign(
            measured: taken.map { place($0.reading.geometry.pose) },
            to: ([active] + twins).map { ($0.itemID, place($0.pose)) })

        // The active piece's earlier reading goes too, even when the new one lands on a twin; its grade stays, to hold
        // a new reading that lands on it.
        for entry in taken { readings[entry.from] = nil }
        for (entry, itemID) in zip(taken, assigned).reversed() {
            guard let itemID, let target = target(itemID) else { continue }
            var moved = entry.reading
            if entry.from != itemID {
                // The last grade was another reading's.
                grades[itemID] = nil
                if entry.from == active.itemID, let geometry = try? self.geometry(against: target) {
                    moved.geometry = geometry
                }
            }
            give(moved, to: itemID)
        }
        for twin in [active] + twins where readings[twin.itemID] == nil { grades[twin.itemID] = nil }
        if let landed = assigned.first ?? nil { setActive(landed) }
    }

    /// A piece placed by a measurement is checked by the new one, under the leave tolerances: still placed, its record
    /// takes the new pose; else the record goes, and the piece is to place again. One placed anyway keeps its record.
    private mutating func give(_ reading: TouchReading, to itemID: String) {
        readings[itemID] = reading
        alignedAgain.remove(itemID)
        guard var record = records[itemID], record.status == .placed, !record.anyway else {
            grade(itemID)
            return
        }
        // The walls seen may have moved the ghost and its grade since; the record still says placed.
        grades[itemID] = .placed
        grade(itemID)
        guard grades[itemID] == .placed else {
            records[itemID] = nil
            return
        }
        record.measured = reading.geometry.pose
        record.at = reading.at
        records[itemID] = record
    }

    /// Grades an item's reading, holding a placed grade by the leave tolerances.
    private mutating func grade(_ itemID: String) {
        guard let target = target(itemID), let reading = readings[itemID] else {
            grades[itemID] = nil
            return
        }
        grades[itemID] = Self.grade(reading.geometry.pose, against: target, previous: grades[itemID])
    }

    private mutating func regrade() {
        for itemID in readings.keys { grade(itemID) }
    }

    private mutating func forget(_ itemID: String) {
        readings[itemID] = nil
        grades[itemID] = nil
        records[itemID] = nil
        sentBack.remove(itemID)
        alignedAgain.remove(itemID)
        roundItemIDs.remove(itemID)
        if itemID == activeItemID { stopMeasuring() }
    }

    /// The reading a measured record was confirmed with, as far as the record holds it.
    private mutating func restoreReading(from record: PlacementRecord, target: PlacementTarget) {
        guard let measured = record.measured else { return }
        var method = CornerRegistration.method(for: target)
        if method == .twoCorners, measured.yawDegrees == nil { method = .across }
        let tiltPrecision =
            target.placementClass == .wall ? WallRegistration.tiltPrecisionDegrees(size: target.size) : nil
        readings[record.itemID] = TouchReading(
            geometry: TouchGeometry(pose: measured, tiltPrecisionDegrees: tiltPrecision), method: method,
            size: target.size, at: record.at)
        grades[record.itemID] = record.anyway ? nil : .placed
    }

    // MARK: Records held against edits

    /// Sends back each placed piece whose design moved out from under its record (decision 1301).
    private mutating func holdRecords() {
        for target in targets {
            guard var record = records[target.itemID], record.status == .placed,
                Self.moved(from: record.designed, to: target.designed)
            else { continue }
            if let measured = record.measured, !record.anyway {
                if Self.grade(measured, against: target, previous: .placed) == .placed {
                    record.designed = target.designed
                    records[target.itemID] = record
                    continue
                }
            } else {
                // The record keeps the pose it was confirmed at, so small edits add up.
                let error = PlacementError.between(
                    target: target.designed, measured: record.designed, symmetry: target.yawSymmetry)
                if PlacementGrade.of(error, class: target.placementClass, previous: .placed) == .placed { continue }
            }
            records[target.itemID] = nil
            // A reading taken since the record was made is where the piece stands now.
            if readings[target.itemID].map({ $0.at < record.at && $0.geometry.pose != record.measured }) ?? true {
                restoreReading(from: record, target: target)
            }
            sentBack.insert(target.itemID)
        }
    }

    /// How far a designed center or elevation may differ and be the same pose: 0.001 m (1 mm). Interpretation.
    private static let sameDesignDistance = 0.001
    /// How far a designed yaw or tilt may differ and be the same pose: 0.1°. Interpretation.
    private static let sameDesignDegrees = 0.1

    private static func moved(from earlier: PlacementPose, to later: PlacementPose) -> Bool {
        let error = PlacementError.between(target: later, measured: earlier)
        return error.distance > sameDesignDistance || abs(error.rise ?? 0) > sameDesignDistance
            || abs(error.turnDegrees ?? 0) > sameDesignDegrees || abs(error.tiltDegrees ?? 0) > sameDesignDegrees
    }

    // MARK: Measuring

    private static func orderedTargets(layout: Layout, room: Room, snaps: [SnappedWall]) -> [PlacementTarget] {
        let made = PlacementTargets.make(layout: layout, room: room, snaps: snaps)
        return PlacementOrder.order(made, in: room).compactMap { id in made.first { $0.itemID == id } }
    }

    /// `target` with its ghost at the design's pose, so two compare by their design alone.
    private static func withoutGhost(_ target: PlacementTarget) -> PlacementTarget {
        var target = target
        target.pose = target.designed
        return target
    }

    /// A wall piece's slide is taken along its wall, unless the reading lies more than `maximumOffWall` out from it:
    /// that reading was taken on another wall, and the whole slide is left to do. Two snaps of one wall lie nearer than
    /// that.
    private static func error(of measured: PlacementPose, against target: PlacementTarget) -> PlacementError {
        var error = PlacementError.between(
            target: target.pose, measured: measured, symmetry: target.yawSymmetry)
        if target.placementClass == .wall {
            let right = WallPieceFace(target: target).viewerRight
            let along = right * error.slide.dot(right)
            if (error.slide - along).length <= PlacementConstants.maximumOffWall { error.slide = along }
        }
        return error
    }

    /// The tilt grades only when two pinches on a piece this size resolve it.
    private static func grade(
        _ measured: PlacementPose, against target: PlacementTarget, previous: PlacementGrade?
    ) -> PlacementGrade {
        PlacementGrade.of(
            error(of: measured, against: target), class: target.placementClass, previous: previous,
            gradesTilt: WallRegistration.resolvesTilt(size: target.size))
    }

    private static func sameSize(_ a: ItemSize, _ b: ItemSize) -> Bool {
        let tolerance = PlacementConstants.sizeTolerance + 1e-12
        return abs(a.width - b.width) <= tolerance && abs(a.depth - b.depth) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }
}
