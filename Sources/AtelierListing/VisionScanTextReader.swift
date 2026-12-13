#if os(macOS)
    import AtelierStudio
    import Foundation
    import ImageIO
    import Vision

    /// The lines of text in an image, read with Vision off the main actor (decision 859): accurate recognition, in
    /// American English, with no language correction, so a hex such as "ece9df" is not "corrected" into a word. The
    /// lines come top to bottom, then left to right.
    public struct VisionScanTextReader: ScanTextReading {
        public init() {}

        public func lines(in source: SurfaceImageSource) async -> [String]? {
            await Task.detached(priority: .userInitiated) { Self.read(source) }.value
        }

        static func read(_ source: SurfaceImageSource) -> [String]? {
            let imageSource: CGImageSource?
            switch source {
            case .file(let url): imageSource = CGImageSourceCreateWithURL(url as CFURL, nil)
            case .data(let data, _): imageSource = CGImageSourceCreateWithData(data as CFData, nil)
            }
            guard let imageSource, let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]
            request.usesLanguageCorrection = false
            request.automaticallyDetectsLanguage = false
            do {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            } catch {
                return nil
            }
            // Vision's boxes have their origin at the lower left: a higher y is nearer the top.
            return (request.results ?? [])
                .sorted { lhs, rhs in
                    let (left, right) = (lhs.boundingBox, rhs.boundingBox)
                    if abs(left.midY - right.midY) > min(left.height, right.height) / 2 {
                        return left.midY > right.midY
                    }
                    return left.minX < right.minX
                }
                .compactMap { $0.topCandidates(1).first?.string }
        }
    }
#endif
