#if os(macOS)
    import AtelierStudio
    import CoreGraphics
    import CoreImage
    import CoreText
    import CoreVideo
    import Foundation
    import ImageIO
    import Synchronization
    import UniformTypeIdentifiers
    import Vision

    /// A photo's separate objects, found with Vision's foreground instance masks, and a chosen set of them cut out on
    /// white (decision 1332). Every Vision call runs off the main actor. The photo is read upright with ImageIO, and
    /// the request's answer is kept per photo, so the numbers `subjects(in:)` lists are the ones `markedPhoto` draws
    /// and `cutOut` keeps.
    public final class VisionSubjectIsolator: PhotoSubjectFinding {
        /// The white around the kept objects, as a share of the longer side of their box: 8%.
        public static let margin = 0.08
        /// The longest side a cut-out may have, in pixels: 3072, so its PNG stays under Tripo's 20 MB.
        public static let maximumSide = 3072
        /// The longest side of the image Vision is given, in pixels: 4096; the cut-out is made from it.
        public static let requestSide = 4096
        /// The longest side of the marked photo, in pixels: 1536, as `PhotoSubjectFinding` promises.
        public static let markedSide = 1536
        /// The most photos whose answers are kept: 12, more than an import's photos.
        public static let cachedPhotos = 12
        /// The marked photo's JPEG quality: 0.9.
        static let markedQuality = 0.9

        private let cache = Mutex<[Analysis]>([])

        public init() {}

        public func subjects(in photo: URL) async -> PhotoSubjects? {
            await Task.detached(priority: .userInitiated) { () -> PhotoSubjects? in
                guard let analysis = try? self.analysis(of: photo) else { return nil }
                return PhotoSubjects(analysis.found)
            }.value
        }

        public func markedPhoto(of photo: URL, subjects: PhotoSubjects, into file: URL) async -> Bool {
            await Task.detached(priority: .userInitiated) { () -> Bool in
                guard let analysis = try? self.analysis(of: photo),
                    let image = analysis.lock.withLock({ Self.marked(analysis, subjects) })
                else { return false }
                return Self.write(image, to: file, type: .jpeg, quality: Self.markedQuality)
            }.value
        }

        public func cutOut(_ photo: URL, keeping: Set<Int>, into file: URL) async throws(PhotoPreparationError) -> Int {
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws(PhotoPreparationError) -> Int in
                    try self.cut(photo, keeping: keeping, into: file)
                }
            }.value
            return try result.get()
        }

        // MARK: - The analysis

        /// One photo read upright and Vision's answer for it. Vision's handler and observation are not `Sendable`;
        /// they are only used under `lock`, one call at a time.
        private final class Analysis: @unchecked Sendable {
            let key: String
            let image: CGImage
            let handler: VNImageRequestHandler
            let observation: VNInstanceMaskObservation?
            let found: [PhotoSubject]
            let lock = NSLock()

            init(
                key: String, image: CGImage, handler: VNImageRequestHandler, observation: VNInstanceMaskObservation?,
                found: [PhotoSubject]
            ) {
                self.key = key
                self.image = image
                self.handler = handler
                self.observation = observation
                self.found = found
            }
        }

        /// The photo's file and its size and date, so a photo written again is read again.
        private static func key(_ photo: URL) -> String {
            let values = try? photo.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let date = values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            return "\(photo.standardizedFileURL.path)|\(values?.fileSize ?? -1)|\(date)"
        }

        private func analysis(of photo: URL) throws(PhotoPreparationError) -> Analysis {
            let key = Self.key(photo)
            if let kept = cache.withLock({ cache in cache.first { $0.key == key } }) { return kept }
            let analysis = try Self.analyze(photo, key: key)
            return cache.withLock { cache in
                // A photo read twice at once keeps the first answer, so every caller sees one set of numbers.
                if let earlier = cache.first(where: { $0.key == key }) { return earlier }
                cache.append(analysis)
                if cache.count > Self.cachedPhotos { cache.removeFirst(cache.count - Self.cachedPhotos) }
                return analysis
            }
        }

        /// The photo upright, at most `requestSide` on its longer side.
        static func uprightImage(_ photo: URL) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(photo as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: requestSide,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }

        private static func analyze(_ photo: URL, key: String) throws(PhotoPreparationError) -> Analysis {
            guard let image = uprightImage(photo) else { throw .unreadable }
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                throw .unavailable
            }
            let observation = request.results?.first
            var found: [PhotoSubject] = []
            if let observation {
                guard let read = subjects(in: observation.instanceMask, instances: observation.allInstances) else {
                    throw .unavailable
                }
                found = read
            }
            return Analysis(key: key, image: image, handler: handler, observation: observation, found: found)
        }

        /// Each instance's box and share, read from the mask's labels: 0 is the background, and each other value is
        /// an instance's number. The mask's first row is the photo's top.
        private static func subjects(in mask: CVPixelBuffer, instances: IndexSet) -> [PhotoSubject]? {
            guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return nil }
            CVPixelBufferLockBaseAddress(mask, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
            let width = CVPixelBufferGetWidth(mask)
            let height = CVPixelBufferGetHeight(mask)
            let rowBytes = CVPixelBufferGetBytesPerRow(mask)
            var counts = [Int](repeating: 0, count: 256)
            var minX = [Int](repeating: Int.max, count: 256)
            var minY = [Int](repeating: Int.max, count: 256)
            var maxX = [Int](repeating: -1, count: 256)
            var maxY = [Int](repeating: -1, count: 256)
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    let label = Int(row[x])
                    guard label != 0 else { continue }
                    counts[label] += 1
                    minX[label] = min(minX[label], x)
                    maxX[label] = max(maxX[label], x)
                    minY[label] = min(minY[label], y)
                    maxY[label] = max(maxY[label], y)
                }
            }
            let total = Double(width * height)
            return instances.compactMap { number -> PhotoSubject? in
                guard number > 0, number < 256, counts[number] > 0 else { return nil }
                return PhotoSubject(
                    number: number, x: Double(minX[number]) / Double(width), y: Double(minY[number]) / Double(height),
                    width: Double(maxX[number] - minX[number] + 1) / Double(width),
                    height: Double(maxY[number] - minY[number] + 1) / Double(height),
                    share: Double(counts[number]) / total)
            }
        }

        // MARK: - The cut-out

        private func cut(_ photo: URL, keeping: Set<Int>, into file: URL) throws(PhotoPreparationError) -> Int {
            let analysis = try analysis(of: photo)
            let listed = PhotoSubjects(analysis.found)
            let kept = listed.kept(from: Array(keeping))
            guard let observation = analysis.observation, !kept.isEmpty else { throw .noSubjects }
            let width = Double(analysis.image.width)
            let height = Double(analysis.image.height)
            // The kept objects' box in the image's pixels, from its top left, then the margin around it.
            let boxes = listed.subjects.filter { kept.contains($0.number) }
                .map { CGRect(x: $0.x * width, y: $0.y * height, width: $0.width * width, height: $0.height * height) }
            guard let first = boxes.first else { throw .noSubjects }
            let box = boxes.dropFirst().reduce(first) { $0.union($1) }
            let pad = Self.margin * max(box.width, box.height)
            let crop = box.insetBy(dx: -pad, dy: -pad).integral
            let scale = min(1, Double(Self.maximumSide) / max(crop.width, crop.height))
            let outputWidth = max(1, Int((crop.width * scale).rounded()))
            let outputHeight = max(1, Int((crop.height * scale).rounded()))
            let shortSide = min(outputWidth, outputHeight)
            guard shortSide >= PhotoInstructionText.minimumShortSide else { throw .tooSmall(pixels: shortSide) }
            let masked: CVPixelBuffer
            do {
                masked = try analysis.lock.withLock {
                    try observation.generateMaskedImage(
                        ofInstances: IndexSet(kept), from: analysis.handler, croppedToInstancesExtent: false)
                }
            } catch {
                throw .unavailable
            }
            guard let objects = Self.cgImage(masked),
                let image = Self.onWhite(
                    objects, crop: crop, imageHeight: height, width: outputWidth, height: outputHeight)
            else { throw .unavailable }
            guard Self.write(image, to: file, type: .png) else { throw .unreadable }
            return shortSide
        }

        /// The masked image as a `CGImage` in sRGB, its transparent pixels kept transparent.
        private static func cgImage(_ buffer: CVPixelBuffer) -> CGImage? {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            let image = CIImage(cvPixelBuffer: buffer)
            let context = CIContext(options: [.workingColorSpace: space, .cacheIntermediates: false])
            return context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: space)
        }

        /// The objects over white, cropped to `crop` (in the image's pixels, from its top left; it may reach past the
        /// image, which is white there) and drawn at the output's size.
        private static func onWhite(
            _ objects: CGImage, crop: CGRect, imageHeight: Double, width: Int, height: Int
        ) -> CGImage? {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            let scale = Double(width) / crop.width
            // CoreGraphics counts from the bottom left: the crop's bottom edge is `imageHeight - crop.maxY` up.
            context.scaleBy(x: scale, y: Double(height) / crop.height)
            context.translateBy(x: -crop.minX, y: -(imageHeight - crop.maxY))
            context.draw(objects, in: CGRect(x: 0, y: 0, width: objects.width, height: objects.height))
            return context.makeImage()
        }

        // MARK: - The marked photo

        /// The colors the marks take, one per object in the order listed.
        private static let markColors: [(Double, Double, Double)] = [
            (0.93, 0.16, 0.16), (0.1, 0.45, 0.95), (0.98, 0.65, 0.0), (0.6, 0.2, 0.85), (0.0, 0.7, 0.65),
            (0.95, 0.3, 0.7), (0.45, 0.75, 0.1), (0.55, 0.35, 0.15), (0.2, 0.2, 0.2),
        ]

        /// The photo, at most `markedSide` on its longer side, each listed object's outline traced from its mask and
        /// its number in a colored disc at its box's top left corner.
        private static func marked(_ analysis: Analysis, _ subjects: PhotoSubjects) -> CGImage? {
            let image = analysis.image
            let scale = min(1, Double(markedSide) / Double(max(image.width, image.height)))
            let width = max(1, Int((Double(image.width) * scale).rounded()))
            let height = max(1, Int((Double(image.height) * scale).rounded()))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let listed = subjects.subjects.filter { subject in analysis.found.contains { $0.number == subject.number } }
            var colors: [Int: (Double, Double, Double)] = [:]
            for (index, subject) in listed.enumerated() {
                colors[subject.number] = markColors[index % markColors.count]
            }
            if let mask = analysis.observation?.instanceMask,
                let outline = outlines(mask, colors: colors, markedSide: max(width, height))
            {
                context.interpolationQuality = .none
                context.draw(outline, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            let radius = max(14, Double(max(width, height)) * 0.022)
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, radius * 1.3, nil)
            for subject in listed {
                guard let (red, green, blue) = colors[subject.number] else { continue }
                let centerX = min(max(subject.x * Double(width) + radius, radius), Double(width) - radius)
                let fromTop = min(max(subject.y * Double(height) + radius, radius), Double(height) - radius)
                let center = CGPoint(x: centerX, y: Double(height) - fromTop)
                context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
                context.fillEllipse(
                    in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                context.setLineWidth(max(2, radius * 0.12))
                context.strokeEllipse(
                    in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                let text = NSAttributedString(
                    string: "\(subject.number)",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                            srgbRed: 1, green: 1, blue: 1, alpha: 1),
                    ])
                let line = CTLineCreateWithAttributedString(text)
                let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                context.textPosition = CGPoint(
                    x: center.x - bounds.midX, y: center.y - bounds.midY)
                CTLineDraw(line, context)
            }
            return context.makeImage()
        }

        /// The listed objects' outlines at the mask's size, each in its color, everything else transparent: a mask
        /// pixel is on an outline when a pixel within `thickness` of it belongs to another label.
        private static func outlines(
            _ mask: CVPixelBuffer, colors: [Int: (Double, Double, Double)], markedSide: Int
        ) -> CGImage? {
            guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return nil }
            CVPixelBufferLockBaseAddress(mask, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
            let width = CVPixelBufferGetWidth(mask)
            let height = CVPixelBufferGetHeight(mask)
            let rowBytes = CVPixelBufferGetBytesPerRow(mask)
            // About five of the marked photo's pixels wide.
            let thickness = max(1, Int((5 * Double(max(width, height)) / Double(markedSide)).rounded()))
            func label(_ x: Int, _ y: Int) -> UInt8 {
                guard x >= 0, y >= 0, x < width, y < height else { return 0 }
                return base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)[x]
            }
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let here = label(x, y)
                    guard here != 0, let (red, green, blue) = colors[Int(here)] else { continue }
                    var edge = false
                    search: for dy in -thickness...thickness {
                        for dx in -thickness...thickness where label(x + dx, y + dy) != here {
                            edge = true
                            break search
                        }
                    }
                    guard edge else { continue }
                    let offset = (y * width + x) * 4
                    pixels[offset] = UInt8(red * 255)
                    pixels[offset + 1] = UInt8(green * 255)
                    pixels[offset + 2] = UInt8(blue * 255)
                    pixels[offset + 3] = 255
                }
            }
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let provider = CGDataProvider(data: Data(pixels) as CFData)
            else { return nil }
            return CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }

        // MARK: - Writing

        private static func write(_ image: CGImage, to file: URL, type: UTType, quality: Double? = nil) -> Bool {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard
                let destination = CGImageDestinationCreateWithURL(
                    file as CFURL, type.identifier as CFString, 1, nil)
            else { return false }
            var properties: [CFString: Any] = [:]
            if let quality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            return CGImageDestinationFinalize(destination)
        }
    }
#endif
