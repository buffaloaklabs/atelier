#if os(macOS)
    import CoreGraphics
    import Foundation
    import ImageIO
    import Vision

    /// Vision's feature prints of photos, for the bake-off's approach C (decision 785): a photo becomes a plain vector of
    /// floats at a pinned request revision, and two photos are as close as their vectors' Euclidean distance. Local and
    /// free; no model call.
    public enum FeaturePrinter {
        /// The request revision every stored print was made with; prints of another revision are not comparable.
        public static let revision = VNGenerateImageFeaturePrintRequestRevision2

        public enum PrintError: Error, Equatable, CustomStringConvertible {
            case unreadable(path: String)
            case noPrint(path: String)
            case unexpectedElementType(path: String)

            public var description: String {
                switch self {
                case .unreadable(let path): "\(path) is not an image Vision can read."
                case .noPrint(let path): "Vision made no feature print of \(path)."
                case .unexpectedElementType(let path): "The feature print of \(path) is not made of floats."
                }
            }
        }

        /// The feature print of the image at `url`.
        public static func print(of url: URL) throws -> [Float] {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { throw PrintError.unreadable(path: url.path) }
            let request = VNGenerateImageFeaturePrintRequest()
            request.revision = revision
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])
            guard let observation = request.results?.first else { throw PrintError.noPrint(path: url.path) }
            guard observation.elementType == .float else { throw PrintError.unexpectedElementType(path: url.path) }
            return observation.data.withUnsafeBytes {
                Array($0.bindMemory(to: Float.self).prefix(observation.elementCount))
            }
        }

        /// The Euclidean distance between two prints; infinity when their lengths differ.
        public static func distance(_ a: [Float], _ b: [Float]) -> Float {
            guard a.count == b.count else { return .infinity }
            var sum: Float = 0
            for index in a.indices {
                let difference = a[index] - b[index]
                sum += difference * difference
            }
            return sum.squareRoot()
        }
    }
#endif
