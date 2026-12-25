#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    @MainActor
    @Suite struct ListingPhotoPickerTests {
        /// A made-up plain photo of `width` by `height` pixels.
        private static func photo(_ width: Int, _ height: Int, in folder: URL, named name: String) throws -> URL {
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let file = folder.appending(path: name)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: file)
            return file
        }

        private final class Chosen { var indices: [Int] = [] }

        /// A window that says it is key, so a click acts at once instead of being taken as the one that activates it.
        private final class KeyWindow: NSWindow {
            override var canBecomeKey: Bool { true }
            override var isKeyWindow: Bool { true }
        }

        @Test func aPhotoIsNamedWithWhatIsShownUnderIt() throws {
            let usd = { (amount: Decimal) in Money(amount: amount, currency: "USD") }
            let photo = try #require(URL(string: "https://shop.example.com/1.jpg"))
            let offer = GenerationOffer(
                photos: [photo, photo, photo, photo], stats: [nil, nil, nil, nil], preselected: 0, estimate: usd(0.3),
                monthToDate: usd(0), cap: usd(10),
                matches: [
                    nil, SelectionPhotoMatch(hand: .same, reason: "Right-hand chaise, walnut legs"),
                    SelectionPhotoMatch(hand: .other, reason: "Left-hand chaise: to be mirrored"), nil,
                ], ownPhotos: [3])
            #expect(offer.spokenLabel(at: 0) == "Photo 1")
            #expect(offer.spokenLabel(at: 1) == "Photo 2, Right-hand chaise, walnut legs")
            #expect(offer.spokenLabel(at: 2) == "Photo 3, Left-hand chaise: to be mirrored, mirrored after")
            // Its caption would only repeat "Your photo".
            #expect(offer.spokenLabel(at: 3) == "Your photo 4")
            #expect(
                StylePhotoThumbnail.spokenLabel(style: "Japandi", credit: "Made-up Studio")
                    == "Photo of Japandi, Made-up Studio")
        }

        /// Wide photos are cropped to square thumbnails, and each click lands on the thumbnail under the pointer, not on
        /// a neighbor's hidden side.
        @Test func aClickChoosesTheThumbnailUnderThePointer() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: "picker-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let photos = try [(400, 100), (100, 100), (400, 100), (100, 100)].enumerated().map { index, size in
                try Self.photo(size.0, size.1, in: folder, named: "\(index).png")
            }
            let usd = { (amount: Decimal) in Money(amount: amount, currency: "USD") }
            let offer = GenerationOffer(
                photos: photos, stats: [nil, nil, nil, nil], preselected: 0, estimate: usd(0.3), monthToDate: usd(0),
                cap: usd(10))
            let chosen = Chosen()
            let size = CGSize(width: 560, height: 134)
            let view = NSHostingView(
                rootView: ListingPhotoPicker(
                    offer: offer, selected: 0, choose: { chosen.indices.append($0) }, addFiles: { _ in },
                    addData: { _ in }
                ).frame(width: size.width, height: size.height))
            view.frame = CGRect(origin: .zero, size: size)
            let window = KeyWindow(
                contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.orderFrontRegardless()
            defer { window.close() }
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            // Both edges of each 96-point thumbnail, 8 points apart, from a 2-point margin.
            for index in photos.indices {
                for inset in [8.0, 88.0] {
                    let point = CGPoint(x: 2 + Double(index) * 104 + inset, y: size.height - 50)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        let event = try #require(
                            NSEvent.mouseEvent(
                                with: type, location: point, modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                pressure: type == .leftMouseDown ? 1 : 0))
                        window.sendEvent(event)
                    }
                    try await Task.sleep(for: .milliseconds(30))
                }
            }
            #expect(chosen.indices == [0, 0, 1, 1, 2, 2, 3, 3])
        }
    }
#endif
