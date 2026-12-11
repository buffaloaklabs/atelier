import AtelierCore
import Foundation

/// What the headset shows: a room, a layout in it, and the models of the items whose piece has one (decision 523).
public struct SceneMessage: Codable, Sendable, Equatable {
    /// Names this send, so the headset's `shown` or `refused` answers it.
    public var sendID: UUID
    public var room: Room
    public var layout: Layout
    /// The room and layout in words, "living-rect – good".
    public var layoutName: String
    /// What makes the layout invalid, in words, when it is.
    public var invalidSummary: String?
    /// One per item whose piece has a model, naming the model by its SHA-256.
    public var models: [ItemModel]

    public init(
        sendID: UUID, room: Room, layout: Layout, layoutName: String, invalidSummary: String?, models: [ItemModel]
    ) {
        self.sendID = sendID
        self.room = room
        self.layout = layout
        self.layoutName = layoutName
        self.invalidSummary = invalidSummary
        self.models = models
    }

    /// This scene with its room and layout validated, its models naming items of the layout, once each, by valid
    /// digests and sizes within `limits`; `.malformed` with the reason otherwise.
    public func checked(limits: FrameLimits = .standard) throws(LinkError) -> SceneMessage {
        let room: Room
        let layout: Layout
        do {
            room = try self.room.validated()
            layout = try self.layout.validated(in: room)
        } catch {
            throw .malformed("the scene's room or layout is invalid: \(error.description)")
        }
        var seen: Set<String> = []
        for model in models {
            guard layout.item(model.itemID) != nil else {
                throw .malformed("a model names \(model.itemID), which is not an item of the layout")
            }
            guard seen.insert(model.itemID).inserted else {
                throw .malformed("\(model.itemID) is given two models")
            }
            guard LinkFrame.isDigest(model.digest) else {
                throw .malformed("\(model.itemID)'s model digest is not 64 lowercase hex digits")
            }
            guard model.byteCount > 0, model.byteCount <= limits.modelBody else {
                throw .malformed("\(model.itemID)'s model is \(model.byteCount) bytes")
            }
        }
        var checked = self
        checked.room = room
        checked.layout = layout
        return checked
    }
}

/// An item's model, named by the SHA-256 of its USDZ file.
public struct ItemModel: Codable, Sendable, Equatable {
    public var itemID: String
    /// 64 lowercase hex digits.
    public var digest: String
    public var byteCount: Int

    public init(itemID: String, digest: String, byteCount: Int) {
        self.itemID = itemID
        self.digest = digest
        self.byteCount = byteCount
    }
}

/// The JSON header of a model frame; the model's bytes follow as the frame's body.
public struct ModelHeader: Codable, Sendable, Equatable {
    public var digest: String
    public var byteCount: Int

    public init(digest: String, byteCount: Int) {
        self.digest = digest
        self.byteCount = byteCount
    }
}
