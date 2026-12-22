#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// `--listing-script`, `--listing-url`, `--listing-stop` and `--listing-photo` (decision 451).
    struct StudioListingLaunchOptionsTests {
        private let script = ["--listing-script", "Fixtures/studio/listing-script.json"]
        private let house = ["--fixture-house", "build/studio-house"]
        private let url = ["--listing-url", "https://shop.example.com/p/made-up-lounge-chair/"]

        @Test func listingURLNeedsScript() {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-url", "without --listing-script")) {
                try StudioLaunchOptions.parse(["app"] + house + url)
            }
        }

        /// No screenshot or scripted launch collects the live inbox (decision 502).
        @Test func screenshotLaunchesNeverCollectTheLiveInbox() {
            let services = StudioServices(listingInbox: URL(fileURLWithPath: "/made-up/inbox"))
            #expect(
                StudioApp.servicesForLaunch(services, arguments: ["x", "--screenshot", "/tmp/a.png"]).listingInbox
                    == nil)
            #expect(
                StudioApp.servicesForLaunch(services, arguments: ["x", "--listing-script", "/tmp/s.json"]).listingInbox
                    == nil)
            #expect(StudioApp.servicesForLaunch(services, arguments: ["x"]).listingInbox == services.listingInbox)
        }

        /// Only a plain launch resumes pending generations (decision 645).
        @Test func onlyAPlainLaunchResumesPendingGenerations() throws {
            #expect(try StudioLaunchOptions.parse(["app"]).resumesPendingGenerations)
            #expect(!(try StudioLaunchOptions.parse(["app", "--house", "/made-up/house"]).resumesPendingGenerations))
            #expect(!(try StudioLaunchOptions.parse(["app"] + house).resumesPendingGenerations))
            #expect(!(try StudioLaunchOptions.parse(["app"] + house + inbox).resumesPendingGenerations))
            #expect(
                !(try StudioLaunchOptions.parse(["app", "--screenshot", "/made-up/a.png"]).resumesPendingGenerations))
        }

        // MARK: Several rows (decision 616)

        @Test func listingRowsNeedTheFixtureHouseAndNoScript() throws {
            let rows = ["--listing-rows", "Fixtures/studio/listing-rows.json"]
            #expect(throws: StudioLaunchOptions.ParseError.listingScriptNeedsFixtureHouse) {
                try StudioLaunchOptions.parse(["app"] + rows)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-rows", "--listing-script")) {
                try StudioLaunchOptions.parse(["app"] + house + rows + script)
            }
            let options = try StudioLaunchOptions.parse(["app"] + house + rows)
            #expect(options.listingRows?.lastPathComponent == "listing-rows.json")
            // A launch with made-up rows reads no Keychain.
            let services = StudioServices(listingInbox: URL(fileURLWithPath: "/made-up/inbox"))
            #expect(StudioApp.servicesForLaunch(services, arguments: ["x"] + rows).listingInbox == nil)
        }

        /// The shots' rows file reads, every script it names reads, and every stop is one the launch knows.
        @Test func theShotsRowsFileReads() throws {
            let fixtures = try FixtureCatalog()
            let rows = try ContractCoding.decoder.decode(
                ListingRowsScript.self,
                from: Data(contentsOf: fixtures.root.appending(path: "studio/listing-rows.json")))
            #expect(rows.rows.count >= 4)
            for row in rows.rows {
                #expect(["reading", "review", "offer", "generating", "failed"].contains(row.stop))
                _ = try ContractCoding.decoder.decode(
                    ListingScript.self, from: Data(contentsOf: fixtures.root.appending(path: row.script)))
                #expect(URL(string: row.url)?.host()?.hasSuffix("example.com") == true)
            }
        }

        // MARK: Made-up waiting products (decision 507)

        private let inbox = ["--listing-inbox", "/made-up/inbox"]

        @Test func listingInboxNeedsTheFixtureHouse() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-inbox", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app"] + inbox)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-inbox", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "build/house"] + inbox)
            }
            #expect(try StudioLaunchOptions.parse(["app"] + house + inbox).listingInbox?.path == "/made-up/inbox")
        }

        @Test func openWaitingNeedsTheInboxAndAScript() throws {
            let open = ["--open-waiting", "1"]
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--open-waiting", "without --listing-inbox")) {
                try StudioLaunchOptions.parse(["app"] + house + script + open)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--open-waiting", "without --listing-script")) {
                try StudioLaunchOptions.parse(["app"] + house + inbox + open)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--open-waiting", "--listing-url")) {
                try StudioLaunchOptions.parse(["app"] + house + inbox + script + open + url)
            }
            let parsed = try StudioLaunchOptions.parse(
                ["app"] + house + inbox + script + open + ["--listing-stop", "failed"])
            #expect(parsed.openWaiting == 1 && parsed.listingStop == .failed)
        }

        @Test func nowIsAllowedWithTheInbox() throws {
            let parsed = try StudioLaunchOptions.parse(["app"] + house + inbox + ["--now", "2026-12-09T18:00:00Z"])
            #expect(parsed.now != nil)
        }

        @Test func aScreenshotLaunchCollectsOnlyTheNamedInbox() {
            let services = StudioServices(listingInbox: URL(fileURLWithPath: "/made-up/live"))
            let replaced = StudioApp.servicesForLaunch(
                services,
                arguments: ["x", "--fixture-house", "/h", "--listing-inbox", "/made-up/shot", "--screenshot", "/a.png"])
            #expect(replaced.listingInbox?.path == "/made-up/shot")
        }

        /// Only a launch that is neither a screenshot nor scripted reads the live inbox and the data directory's
        /// queue; a made-up inbox moves into a work folder, never the data directory (decisions 502 and 507).
        @Test @MainActor func theWaitingQueueKeepsLaunchesAwayFromTheOwnersQueue() throws {
            let live = URL(fileURLWithPath: "/made-up/live")
            let plain = try StudioLaunch.waitingQueue(for: StudioLaunchOptions.parse(["app"]), inbox: live)
            #expect(plain?.inbox == live)
            #expect(
                try StudioLaunch.waitingQueue(
                    for: StudioLaunchOptions.parse(["app"] + house + ["--screenshot", "/a.png"]), inbox: nil) == nil)
            #expect(
                try StudioLaunch.waitingQueue(for: StudioLaunchOptions.parse(["app"] + house + script), inbox: nil)
                    == nil)
            let made = try #require(
                try StudioLaunch.waitingQueue(
                    for: StudioLaunchOptions.parse(["app"] + house + inbox + ["--screenshot", "/a.png"]),
                    inbox: URL(fileURLWithPath: "/made-up/inbox")))
            #expect(made.inbox?.path == "/made-up/inbox")
            #expect(made.queue.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        }

        /// A launch over a conversation script reads neither the owner's inbox nor Keychain (decision 1218).
        @Test @MainActor func aConversationScriptKeepsToMadeUpServices() async throws {
            let script = ["--room", "living-rect", "--conversation-script", "/made-up/c.json"]
            var services = StudioServices(listingInbox: URL(fileURLWithPath: "/made-up/live"))
            services.claudeAccount = StandInClaudeAccountReader(status: .signedOut)
            let replaced = StudioApp.servicesForLaunch(services, arguments: ["app"] + house + script)
            #expect(replaced.listingInbox == nil)
            #expect(await replaced.claudeAccount?.read() == .signedIn(StandInClaudeAccountReader.madeUpAccount))
            #expect(
                try StudioLaunch.waitingQueue(
                    for: StudioLaunchOptions.parse(["app"] + house + script),
                    inbox: URL(fileURLWithPath: "/made-up/live")) == nil)
        }

        /// The suggestion index of a scripted launch is a new temporary folder, never the data directory's.
        @Test @MainActor func aScriptedLaunchsDataIsTemporary() throws {
            let room = ["app"] + house + ["--room", "living-rect"]
            #expect(try StudioLaunch.temporaryDataFolder(for: StudioLaunchOptions.parse(room)) == nil)
            for flags in [
                ["--conversation-script", "/made-up/c.json"], ["--catalogs-demo"],
                ["--suggestion-script", "/made-up/s.json"],
            ] {
                let options = try StudioLaunchOptions.parse(room + flags)
                let first = try #require(StudioLaunch.temporaryDataFolder(for: options), "\(flags)")
                #expect(first.path.hasPrefix(FileManager.default.temporaryDirectory.path))
                #expect(first != StudioLaunch.temporaryDataFolder(for: options))
            }
        }

        @Test func generationSettingsParses() throws {
            #expect(try StudioLaunchOptions.parse(["app"] + house + ["--generation-settings"]).generationSettings)
        }

        @Test func accountSettingsParses() throws {
            #expect(try StudioLaunchOptions.parse(["app"] + house + ["--account-settings"]).accountSettings)
        }

        /// A screenshot or scripted launch reads the made-up Claude account, never the one the app gives; any other
        /// launch keeps it (decision 1181).
        @MainActor @Test func aScreenshotLaunchShowsTheMadeUpClaudeAccount() async throws {
            var services = StudioServices()
            services.claudeAccount = StandInClaudeAccountReader(status: .signedOut)
            let shot = StudioApp.servicesForLaunch(services, arguments: ["app"] + house + ["--screenshot", "x.png"])
            #expect(await shot.claudeAccount?.read() == .signedIn(StandInClaudeAccountReader.madeUpAccount))
            let scripted = StudioApp.servicesForLaunch(services, arguments: ["app"] + house + script)
            #expect(await scripted.claudeAccount?.read() == .signedIn(StandInClaudeAccountReader.madeUpAccount))
            let plain = StudioApp.servicesForLaunch(services, arguments: ["app"] + house)
            #expect(await plain.claudeAccount?.read() == .signedOut)
        }

        /// A scripted launch keeps its secrets in memory, set before any scene reads them, whatever store the app
        /// gives; any other launch keeps the given store.
        @Test func aScriptedLaunchNeverReachesTheGivenStore() throws {
            let given = InMemorySecretStore()
            var services = StudioServices()
            services.secrets = given
            let scripted = StudioApp.servicesForLaunch(services, arguments: ["app"] + house + script)
            #expect((scripted.secrets as? InMemorySecretStore) !== given)
            #expect(scripted.secrets?.hasSecret(for: .tripo) == true)
            let plain = StudioApp.servicesForLaunch(services, arguments: ["app"] + house)
            #expect((plain.secrets as? InMemorySecretStore) === given)
            // A screenshot launch reads no Keychain either, and shows no key (the review's M11).
            let shot = StudioApp.servicesForLaunch(services, arguments: ["app"] + house + ["--screenshot", "x.png"])
            #expect((shot.secrets as? InMemorySecretStore) !== given)
            #expect(shot.secrets?.hasSecret(for: .tripo) == false)
        }

        /// Every made-up listing script the screenshots use reads.
        @Test func everyListingScriptReads() throws {
            let folder = try FixtureCatalog().root.appending(path: "studio")
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasPrefix("listing-script") && $0.hasSuffix(".json") }
            #expect(names.count >= 6)
            for name in names {
                _ = try ContractCoding.decoder.decode(
                    ListingScript.self, from: Data(contentsOf: folder.appending(path: name)))
            }
        }

        @Test func listingScriptNeedsFixtureHouse() {
            #expect(throws: StudioLaunchOptions.ParseError.listingScriptNeedsFixtureHouse) {
                try StudioLaunchOptions.parse(["app"] + script)
            }
            #expect(throws: StudioLaunchOptions.ParseError.listingScriptNeedsFixtureHouse) {
                try StudioLaunchOptions.parse(["app", "--house", "build/house"] + script)
            }
        }

        /// `--finish-off` turns a part's finish off in the placing step, and needs it (decision 547).
        @Test func finishOffParses() throws {
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + script + url + ["--listing-stop", "placing", "--finish-off", "legs"])
            #expect(options.finishOff == .legs)
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--finish-off", "arms")) {
                try StudioLaunchOptions.parse(
                    ["app"] + house + script + url + ["--listing-stop", "placing", "--finish-off", "arms"])
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--finish-off", "without --listing-stop placing")
            ) {
                try StudioLaunchOptions.parse(["app"] + house + script + url + ["--finish-off", "upholstery"])
            }
        }

        /// `--listing-own-photo` adds a made-up photo of the owner's to the offer, only over a script (decision 1280).
        @Test func listingOwnPhotoNeedsAScriptedListing() throws {
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + script + url + ["--listing-stop", "offer", "--listing-own-photo"])
            #expect(options.listingOwnPhoto)
            #expect(try !StudioLaunchOptions.parse(["app"] + house + script + url).listingOwnPhoto)
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--listing-own-photo", "without --listing-script")
            ) {
                try StudioLaunchOptions.parse(["app"] + house + ["--listing-own-photo"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-own-photo", "without --listing-url"))
            {
                try StudioLaunchOptions.parse(["app"] + house + script + ["--listing-own-photo"])
            }
        }

        @Test func stopValuesParse() throws {
            for stop in StudioLaunchOptions.ListingStop.allCases {
                let options = try StudioLaunchOptions.parse(
                    ["app"] + house + script + url + ["--listing-stop", stop.rawValue, "--listing-photo", "1"])
                #expect(options.listingStop == stop)
                #expect(options.listingPhoto == 1)
                #expect(options.listingURL?.host() == "shop.example.com")
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--listing-stop", "paying")) {
                try StudioLaunchOptions.parse(["app"] + house + script + url + ["--listing-stop", "paying"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--listing-url", "file:///etc/hosts")) {
                try StudioLaunchOptions.parse(["app"] + house + script + ["--listing-url", "file:///etc/hosts"])
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting(
                    "--listing-stop", "without --listing-url or --open-waiting")
            ) {
                try StudioLaunchOptions.parse(["app"] + house + script + ["--listing-stop", "offer"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-url", "--compare-all")) {
                try StudioLaunchOptions.parse(["app"] + house + script + url + ["--compare-all"])
            }
        }

        /// `--listing-instruction` puts words in the box, so it needs a scripted offer (decision 1336).
        @Test func listingInstructionNeedsAScriptAndAnOfferStop() throws {
            let words = ["--listing-instruction", "Isolate the lounge chair."]
            for stop in ["offer", "prepared", "edited"] {
                let options = try StudioLaunchOptions.parse(
                    ["app"] + house + script + url + ["--listing-stop", stop] + words)
                #expect(options.listingInstruction == "Isolate the lounge chair.")
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting(
                    "--listing-instruction", "without --listing-script")
            ) {
                try StudioLaunchOptions.parse(["app"] + house + words)
            }
            let stopError = StudioLaunchOptions.ParseError.conflicting(
                "--listing-instruction", "without --listing-stop offer, prepared or edited")
            #expect(throws: stopError) {
                try StudioLaunchOptions.parse(["app"] + house + script + url + words)
            }
            #expect(throws: stopError) {
                try StudioLaunchOptions.parse(
                    ["app"] + house + script + url + ["--listing-stop", "generating"] + words)
            }
            #expect(throws: StudioLaunchOptions.ParseError.missingValue("--listing-instruction")) {
                try StudioLaunchOptions.parse(["app"] + house + script + url + ["--listing-instruction"])
            }
        }

        @Test func preparedIsAListingStop() throws {
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + script + url + ["--listing-stop", "prepared"])
            #expect(options.listingStop == .prepared)
        }

        /// `edited`: the photo edited by the stand-in editor, which only this script asks for (decision 1339). It holds
        /// the busy photo's parts, so its boxes are the shapes drawn too.
        @Test func editedIsAListingStop() throws {
            let options = try StudioLaunchOptions.parse(["app"] + house + script + url + ["--listing-stop", "edited"])
            #expect(options.listingStop == .edited)
            let root = try FixtureCatalog().root
            func decoded(_ name: String) throws -> ListingScript {
                try ContractCoding.decoder.decode(
                    ListingScript.self, from: Data(contentsOf: root.appending(path: "studio/\(name).json")))
            }
            let edited = try decoded("listing-script-offer-edit")
            #expect(edited.editor == true && edited.reading?.needsEdit == true)
            #expect(edited.subjects == (try decoded("listing-script-offer-busy")).subjects)
        }

        /// The busy script's boxes are the shapes the launch draws: outside them the made-up photo is white, and each
        /// box is as tight as its shape.
        @Test func theBusyPhotoMatchesItsScript() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let busy = try #require(try ListingScriptAssets.write(into: folder).busy)
            let decoded = try ContractCoding.decoder.decode(
                ListingScript.self,
                from: Data(
                    contentsOf: try FixtureCatalog().root.appending(path: "studio/listing-script-offer-busy.json")))
            let parts = try #require(decoded.subjects?.first)
            let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: busy.photo)))
            let (width, height) = (Double(bitmap.pixelsWide), Double(bitmap.pixelsHigh))
            #expect(width == Double(decoded.photoStats[0].pixelWidth))
            var bounds: [Int: (left: Int, top: Int, right: Int, bottom: Int)] = [:]
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                    let color = try #require(bitmap.colorAt(x: x, y: y))
                    guard min(color.redComponent, color.greenComponent, color.blueComponent) < 0.98 else { continue }
                    let part = parts.first { $0.holds((Double(x) + 0.5) / width, (Double(y) + 0.5) / height) }
                    guard let number = part?.number else {
                        Issue.record("a mark outside every box at \(x), \(y)")
                        return
                    }
                    let old = bounds[number] ?? (x, y, x, y)
                    bounds[number] = (min(old.left, x), min(old.top, y), max(old.right, x), max(old.bottom, y))
                }
            }
            for part in parts {
                let drawn = try #require(bounds[part.number])
                #expect(abs(Double(drawn.left) - part.x * width) <= 8)
                #expect(abs(Double(drawn.top) - part.y * height) <= 8)
                #expect(abs(Double(drawn.right) - (part.x + part.width) * width) <= 8)
                #expect(abs(Double(drawn.bottom) - (part.y + part.height) * height) <= 8)
            }
        }

        /// `art-crop`: the piece sheet over a wall art listing's best photo, its crop proposed (decision 1200). The
        /// shot's script reads the framed print's page as wall art and serves the made-up framed print for its
        /// second photo.
        @Test func artCropIsAListingStop() throws {
            let art = ["--listing-script", "Fixtures/studio/listing-script-wall-art.json"]
            let address = ["--listing-url", "https://shop.example.com/made-up-framed-print"]
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + art + address + ["--listing-stop", "art-crop"])
            #expect(options.listingStop == .artCrop)
            #expect(StudioLaunchOptions.ListingStop(rawValue: "art-crop") == .artCrop)
            let fixtures = try FixtureCatalog()
            let wallArt = try ContractCoding.decoder.decode(
                ListingScript.self,
                from: Data(contentsOf: fixtures.root.appending(path: "studio/listing-script-wall-art.json")))
            #expect(wallArt.page == "listings/pages/wall-art-framed.page.json")
            #expect(wallArt.kind == .wallArt)
            #expect(wallArt.artPhoto == 1)
        }
    }
#endif
