import AtelierCore
import Foundation

// The checks a change message passes before it is used, and the message each goes as (decision 2107). The types are
// `AtelierCore`'s, so the Mac's window reads them without the link (decision 2112).

extension ChangeRequest {
    func check() throws(LinkError) {
        try Self.check(itemIDs)
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw .malformed("a change says nothing")
        }
        guard words.count <= Self.maximumWords else {
            throw .malformed("a change's words are \(words.count) characters")
        }
    }

    static func check(_ itemIDs: [String]) throws(LinkError) {
        guard !itemIDs.isEmpty, itemIDs.count <= maximumItems, Set(itemIDs).count == itemIDs.count else {
            throw .malformed("a change names \(itemIDs.count) items, or one twice")
        }
        guard itemIDs.allSatisfy({ !$0.isEmpty && $0.count <= 80 }) else {
            throw .malformed("a change names an item by no ID or too long a one")
        }
    }
}

extension ChangeAction.Kind {
    var namesAChange: Bool {
        switch self {
        case .begin, .finish, .allow: false
        default: true
        }
    }
}

extension ChangeAction {
    func check() throws(LinkError) {
        guard (changeID != nil) == kind.namesAChange, (cents != nil) == (kind == .allow),
            (choice != nil) == (kind == .choose)
        else { throw .malformed("a \(kind.rawValue) says too little or too much") }
        guard cents ?? 0 >= 0, cents ?? 0 <= ChangeTerms.maximumCents else {
            throw .malformed("an allowance of \(cents ?? 0) cents")
        }
    }
}

extension ChangeState {
    func check() throws(LinkError) {
        try ChangeRequest.check(itemIDs)
        let choices = choices ?? []
        guard (phase == .asking) == !choices.isEmpty, choices.count <= Self.maximumChoices,
            Set(choices.map(\.id)).count == choices.count
        else { throw .malformed("a change that is \(phase.rawValue) offers \(choices.count) choices, or one twice") }
        let notes = product?.notes ?? []
        guard notes.count <= Self.maximumNotes else { throw .malformed("a product has \(notes.count) notes") }
        let texts = [line, product?.name, product?.maker, product?.price, product?.credit].compactMap(\.self)
        guard (texts + notes + choices.map(\.title)).allSatisfy({ $0.count <= Self.maximumLine }) else {
            throw .malformed("a change's text is longer than \(Self.maximumLine) characters")
        }
        let thumbnails = [product?.thumbnail].compactMap(\.self) + choices.compactMap(\.thumbnail)
        guard thumbnails.allSatisfy({ !$0.isEmpty && $0.count <= Self.maximumThumbnail }) else {
            throw .malformed("a change's picture is empty or too large")
        }
    }
}

extension ChangeTerms {
    func check() throws(LinkError) {
        guard !offers.isEmpty, offers.count <= Self.maximumOffers, Set(offers).count == offers.count else {
            throw .malformed("the terms offer \(offers.count) amounts, or one twice")
        }
        guard (offers + [modelCents, usual ?? 0, left ?? 0]).allSatisfy({ (0...Self.maximumCents).contains($0) }),
            monthLeft >= 0
        else { throw .malformed("the terms name an amount out of range") }
    }
}

extension PieceThumb {
    func check() throws(LinkError) {
        guard PieceThumbs.names(pieceID) else { throw .malformed("a thumb names no piece") }
    }
}

extension PieceThumbs {
    static func names(_ pieceID: String) -> Bool { !pieceID.isEmpty && pieceID.count <= 200 }

    func check() throws(LinkError) {
        for list in [offered, up, down] {
            guard list.count <= Self.maximumPieces, list.allSatisfy(Self.names) else {
                throw .malformed("the thumbs name \(list.count) pieces, or one by no ID or too long a one")
            }
        }
    }
}

extension HeadsetChange {
    var message: LinkMessage {
        switch self {
        case .request(let request): .change(request)
        case .action(let action): .changeAction(action)
        case .thumb(let thumb): .pieceThumb(thumb)
        }
    }
}

extension MacChange {
    var message: LinkMessage {
        switch self {
        case .state(let state): .changeState(state)
        case .terms(let terms): .changeTerms(terms)
        case .thumbs(let thumbs): .pieceThumbs(thumbs)
        }
    }
}
