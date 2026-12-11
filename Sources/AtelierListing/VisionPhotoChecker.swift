#if os(macOS)
    import AtelierStudio
    import Foundation
    import ImageIO
    import Vision

    /// A photo's words and separate pieces, read with Vision off the main actor (decision 544): fast text recognition,
    /// and objectness-based saliency's objects at least `PhotoContent.minimumObjectShare` of the frame.
    public struct VisionPhotoChecker: PhotoContentChecking {
        public init() {}

        public func content(of file: URL) async -> PhotoContent? {
            await Task.detached(priority: .utility) { Self.read(file) }.value
        }

        static func read(_ file: URL) -> PhotoContent? {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .fast
            text.usesLanguageCorrection = false
            let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([text, saliency])
            } catch {
                return nil
            }
            let characters = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                .reduce(0) { $0 + $1.filter { !$0.isWhitespace }.count }
            let objects = (saliency.results?.first?.salientObjects ?? []).filter {
                Double($0.boundingBox.width * $0.boundingBox.height) >= PhotoContent.minimumObjectShare
            }
            return PhotoContent(textCharacters: characters, salientObjects: objects.count)
        }
    }
#endif
