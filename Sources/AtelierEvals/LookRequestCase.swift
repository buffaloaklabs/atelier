import AtelierCore
import AtelierDesigner
import CoreGraphics
import Foundation

/// One made-up request of the small eval of matching looks (decision 2126): what was asked for, the piece as it is, the
/// products offered, and those that suit it. All of them are in `Evals/look-requests/cases.json`.
public struct LookRequestCase: Codable, Sendable, Equatable {
    public var words: String
    /// A line on the piece as it is, which "darker" is relative to.
    public var current: String
    /// The IDs of the products offered, in the order shown.
    public var products: [String]
    /// The products one of which must be named first; empty when none suits.
    public var best: [String]
    /// The products that plainly do not suit, which must not be named.
    public var never: [String]

    public init(words: String, current: String, products: [String], best: [String], never: [String]) {
        self.words = words
        self.current = current
        self.products = products
        self.best = best
        self.never = never
    }

    /// Whether `answers` suit the request, taken as the app takes them, every good one before any close one: one of
    /// `best` first and none of `never`; where nothing suits, none at all, since the app tries a close one too. Whether
    /// the first is good or close is not compared.
    public func passes(_ answers: [LookMatchAnswer]) -> Bool {
        guard !best.isEmpty else { return answers.isEmpty }
        guard let first = answers.first(where: \.isGood) ?? answers.first, best.contains(first.id) else { return false }
        return !answers.contains { never.contains($0.id) }
    }
}

/// The eval's file: its made-up products, and the requests over them.
public struct LookRequestSet: Codable, Sendable, Equatable {
    public struct Product: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var size: String
        public var price: String
        public var materials: [String]
        /// What its photo shows; `nil` for a product with none.
        public var picture: LookPicture?
    }

    public var products: [Product]
    public var cases: [LookRequestCase]

    /// The set in `file`. Throws `EvalSuiteError` when it does not read, a product is there twice or its picture cannot
    /// be drawn, or a case names a product it does not offer.
    public static func load(from file: URL) throws -> LookRequestSet {
        let set: LookRequestSet
        do {
            set = try ContractCoding.decoder.decode(LookRequestSet.self, from: Data(contentsOf: file))
        } catch {
            throw EvalSuiteError.unreadable(file: file.lastPathComponent, reason: String(describing: error))
        }
        var known: Set<String> = []
        for product in set.products {
            var problems: [String] = []
            if !known.insert(product.id).inserted { problems.append("it is there twice") }
            if let picture = product.picture, picture.image() == nil { problems.append("its picture cannot be drawn") }
            guard problems.isEmpty else { throw EvalSuiteError.invalidCase(id: product.id, problems: problems) }
        }
        for (index, item) in set.cases.enumerated() {
            var problems = item.products.filter { !known.contains($0) }.map { "it offers '\($0)', which is not there" }
            problems += (item.best + item.never).filter { !item.products.contains($0) }
                .map { "it names '\($0)', which it does not offer" }
            problems += item.best.filter(item.never.contains).map { "'\($0)' both suits it and does not" }
            if Set(item.products).count != item.products.count { problems.append("it offers a product twice") }
            guard problems.isEmpty else {
                throw EvalSuiteError.invalidCase(id: "\(index + 1), \"\(item.words)\",", problems: problems)
            }
        }
        return set
    }

    /// The products `item` offers, as the model is shown them, their photos drawn.
    public func products(for item: LookRequestCase) -> [LookProduct] {
        item.products.compactMap { id in
            products.first { $0.id == id }.map {
                LookProduct(
                    id: $0.id, name: $0.name, maker: nil, size: $0.size, price: $0.price, materials: $0.materials,
                    look: nil, photo: $0.picture?.image())
            }
        }
    }
}

/// A made-up product's photo, drawn on white: its shape, and its colors as `#rrggbb`.
public struct LookPicture: Codable, Sendable, Equatable {
    public enum Shape: String, Codable, Sendable, CaseIterable {
        case sofa, table, rug, lamp
    }

    public var shape: Shape
    /// The upholstery, the top, the rug or the shade.
    public var color: String
    /// The legs, the stripes and border, or the stem.
    public var accent: String
    /// Square corners in place of rounded ones; a round table or rug in place of a square one when false.
    public var isSquare: Bool
    public var isStriped: Bool

    public init(shape: Shape, color: String, accent: String, isSquare: Bool = false, isStriped: Bool = false) {
        self.shape = shape
        self.color = color
        self.accent = accent
        self.isSquare = isSquare
        self.isStriped = isStriped
    }

    static let side = 256

    /// `nil` when a color does not read.
    public func image() -> CGImage? {
        guard let main = Self.cgColor(color), let second = Self.cgColor(accent),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Self.side, height: Self.side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        // An edge, so a pale product shows on white and a cushion on its seat.
        context.setStrokeColor(CGColor(srgbRed: 0.35, green: 0.35, blue: 0.35, alpha: 1))
        context.setLineWidth(1.5)
        func fill(_ rect: CGRect, _ color: CGColor, corner: CGFloat = 0) {
            context.setFillColor(color)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.drawPath(using: .fillStroke)
        }
        switch shape {
        case .sofa:
            let corner: CGFloat = isSquare ? 0 : 18
            for x in [44.0, 202.0] { fill(CGRect(x: x, y: 58, width: 10, height: 30), second) }
            fill(CGRect(x: 40, y: 104, width: 176, height: 78), main, corner: corner)
            fill(CGRect(x: 40, y: 84, width: 176, height: 44), main, corner: corner / 3)
            for x in [18.0, 202.0] { fill(CGRect(x: x, y: 84, width: 36, height: 68), main, corner: corner) }
        case .table:
            // From above and in front: the top, then the legs under it.
            for x in [62.0, 184.0] { fill(CGRect(x: x, y: 44, width: 10, height: 86), second) }
            let top = CGRect(x: 38, y: 96, width: 180, height: 90)
            if isSquare {
                fill(top, main)
            } else {
                context.setFillColor(main)
                context.addEllipse(in: top)
                context.drawPath(using: .fillStroke)
            }
        case .rug:
            let rug =
                isSquare ? CGRect(x: 24, y: 56, width: 208, height: 144) : CGRect(x: 36, y: 36, width: 184, height: 184)
            let outline = CGPath(
                roundedRect: rug, cornerWidth: isSquare ? 0 : 92, cornerHeight: isSquare ? 0 : 92, transform: nil)
            context.saveGState()
            context.addPath(outline)
            context.clip()
            context.setFillColor(main)
            context.fill(rug)
            if isStriped {
                context.setFillColor(second)
                for x in stride(from: rug.minX + 16, to: rug.maxX, by: 32) {
                    context.fill(CGRect(x: x, y: rug.minY, width: 16, height: rug.height))
                }
            }
            context.restoreGState()
            context.setStrokeColor(second)
            context.setLineWidth(6)
            context.addPath(outline)
            context.strokePath()
        case .lamp:
            fill(CGRect(x: 122, y: 44, width: 12, height: 100), second)
            fill(CGRect(x: 88, y: 34, width: 80, height: 14), second, corner: 5)
            context.setFillColor(main)
            context.addLines(between: [
                CGPoint(x: 62, y: 136), CGPoint(x: 194, y: 136), CGPoint(x: 164, y: 222), CGPoint(x: 92, y: 222),
            ])
            context.closePath()
            context.drawPath(using: .fillStroke)
        }
        return context.makeImage()
    }

    private static func cgColor(_ hex: String) -> CGColor? {
        guard hex.count == 7, hex.first == "#", let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        func part(_ shift: UInt32) -> CGFloat { CGFloat((value >> shift) & 0xff) / 255 }
        return CGColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
    }
}
