#if os(macOS)
    import AtelierCore
    import AtelierPluginTestSupport
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// `CatalogsModel`, the Catalogs pane's state (decision 950), over made-up plugins, a stand-in network and in-memory
    /// secrets: nothing reaches the network, the Keychain or git, and every folder is temporary.
    @MainActor
    struct CatalogsModelTests {
        nonisolated static let fetched = Date(timeIntervalSince1970: 1_797_315_300)

        private func plugin() -> MockCatalogPlugin {
            var mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
            mock.attribution = "Products from Example Lamps"
            mock.settings = [
                PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true),
                PluginSetting(key: "storeID", label: "Store", secret: false, required: false),
            ]
            return mock
        }

        private struct Fixture {
            var model: CatalogsModel
            var data: URL
            var folder: URL
            var secrets: InMemoryPluginSecrets
            var transport: StandInTransport
        }

        private func fixture(
            fetcher: (any PluginSourceFetching)? = nil, pacers: PluginPacers? = nil
        ) throws -> Fixture {
            let data = try temporaryDirectory()
            let scratch = try temporaryDirectory()
            let mock = plugin()
            let folder = try mock.write(in: scratch)
            let secrets = InMemoryPluginSecrets()
            let transport = mock.transport()
            let model = CatalogsModel(
                dataDirectory: data,
                services: PluginServices(
                    transport: transport, secrets: secrets, fetcher: fetcher, pacers: pacers),
                now: { Self.fetched }, sleep: { _ in })
            return Fixture(model: model, data: data, folder: folder, secrets: secrets, transport: transport)
        }

        private func installed(_ f: Fixture) async throws {
            f.model.beginInstall(f.folder.path)
            await f.model.waitForIdle()
            f.model.confirmInstall()
            await f.model.waitForIdle()
        }

        /// The pane's runs take their turns from the services' pacers (decision 1790).
        @Test func aRunTakesItsTurnsFromTheServicesPacers() async throws {
            let clock = GatedClock()
            let pacers = PluginPacers(now: { clock.now }, sleep: { try await clock.sleep($0) })
            let f = try fixture(pacers: pacers)
            try await installed(f)
            f.model.saveSecret("example-lamps", key: "feedToken", value: "made-up")
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            #expect(!f.transport.requests.isEmpty)
            let afterRun = clock.sleeps.count
            try await pacers.pacer(for: "example-lamps", requestsPerSecond: 10).wait()
            #expect(clock.sleeps.count == afterRun + 1)
        }

        @Test func rowsListNothingBeforeAnInstall() throws {
            let f = try fixture()
            #expect(f.model.rows.isEmpty && f.model.install == nil)
        }

        @Test func nothingIsInstalledUntilConfirmed() async throws {
            let f = try fixture()
            f.model.beginInstall(f.folder.path)
            #expect(f.model.install?.phase == .preparing)
            await f.model.waitForIdle()
            guard case .asking(let lines, let blocked)? = f.model.install?.phase else {
                Issue.record("expected the summary, got \(String(describing: f.model.install))")
                return
            }
            #expect(!blocked && lines.first == "Example Lamps 1.0.0 (id example-lamps, tier 1)")
            #expect(lines.contains("  attribution: Products from Example Lamps"))
            #expect(f.model.rows.isEmpty)
            #expect(PluginStore(dataDirectory: f.data).installedIDs().isEmpty)
            f.model.cancelInstall()
            #expect(f.model.install == nil && PluginStore(dataDirectory: f.data).installedIDs().isEmpty)
            // The staged copy is gone too: no `.staging-` folder is left in the plugin store.
            let root = PluginStore(dataDirectory: f.data).root
            let left = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            #expect(left.filter { $0.hasPrefix(".staging-") }.isEmpty, "\(left)")
            #expect(left.filter { $0 != "trust.json" && $0 != "settings.json" && $0 != ".lock" }.isEmpty, "\(left)")
        }

        @Test func confirmingInstallsAndListsThePlugin() async throws {
            let f = try fixture()
            try await installed(f)
            #expect(f.model.install == nil && f.model.problem == nil)
            let row = try #require(f.model.rows.first)
            #expect(row.id == "example-lamps" && row.intact && row.lastRun == nil)
            #expect(row.missingSettings == ["feedToken"])
            #expect(row.terms.attribution == "Products from Example Lamps")
        }

        @Test func anUnknownFolderFailsWithWords() async throws {
            let f = try fixture()
            f.model.beginInstall("/no/such/plugin-folder")
            #expect(
                {
                    if case .failed? = f.model.install?.phase { return true }
                    return false
                }())
            f.model.confirmInstall()
            await f.model.waitForIdle()
            #expect(f.model.rows.isEmpty)
        }

        @Test func aGitAddressWithoutAFetcherIsRefused() throws {
            let f = try fixture(fetcher: nil)
            f.model.beginInstall("https://example.com/plugins/example-lamps.git")
            #expect(
                {
                    if case .failed(let why)? = f.model.install?.phase { return why.contains("git") }
                    return false
                }())
            #expect(!f.model.canInstallFromGit)
        }

        @Test func aRunNeedsItsRequiredSettingAndSaysSo() async throws {
            let f = try fixture()
            try await installed(f)
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            let refused = try #require(f.model.runResults["example-lamps"])
            #expect(refused.contains("feedToken") && refused.contains("no value"), "\(refused)")
            #expect(f.transport.requests.isEmpty && f.model.rows.first?.lastRun == nil)
            let kept = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            await f.model.waitForIdle()
            #expect(kept)
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            let line = try #require(f.model.runResults["example-lamps"])
            #expect(line.contains("2 products") && line.contains("complete"), "\(line)")
            #expect(f.model.rows.first?.lastRun?.products == 2 && f.transport.requests.count == 1)
            #expect(f.model.running.isEmpty)
            // A complete run is indexed with no model: the products are there, unjudged.
            #expect(line.contains("in Suggest… now, not yet judged"), "\(line)")
            let store = SuggestionStore(dataDirectory: f.data)
            #expect(try store.products().count == 2 && store.judgments().isEmpty)
            // The line never carries the secret.
            #expect(!line.contains("a-made-up-token-value"))
        }

        @Test func aTamperedCopyDoesNotRun() async throws {
            let f = try fixture()
            try await installed(f)
            _ = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            await f.model.waitForIdle()
            let copy = PluginStore(dataDirectory: f.data).folder("example-lamps").appending(
                path: "tests/basic/feed.csv")
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.path)
            try Data("tampered".utf8).write(to: copy)
            f.model.reload()
            await f.model.waitForIdle()
            #expect(f.model.rows.first?.intact == false)
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            #expect(f.model.runResults["example-lamps"]?.contains("changed since you accepted") == true)
            #expect(f.transport.requests.isEmpty)
        }

        @Test func aSecretIsNeverKeptInTheModel() async throws {
            let f = try fixture()
            try await installed(f)
            let kept = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            await f.model.waitForIdle()
            #expect(kept)
            #expect(f.secrets.accounts == ["plugin.example-lamps.feedToken"])
            #expect(f.model.rows.first?.missingSettings.isEmpty == true)
            let status = try #require(f.model.rows.first?.settings.first { $0.key == "feedToken" })
            #expect(status.isSet && status.plainValue == nil)
            #expect(!"\(f.model.rows)".contains("a-made-up-token-value"))
            #expect(f.model.problem?.contains("a-made-up-token-value") != true)
            // Nothing the model holds, nor settings.json, has the value.
            let settings = try? String(
                contentsOf: PluginStore(dataDirectory: f.data).settingsFile, encoding: .utf8)
            #expect(!(settings ?? "").contains("a-made-up-token-value"))
            f.model.removeSecret("example-lamps", key: "feedToken")
            await f.model.waitForIdle()
            #expect(f.secrets.accounts.isEmpty && f.model.rows.first?.missingSettings == ["feedToken"])
        }

        @Test func aTooShortSecretIsRefusedWithWords() async throws {
            let f = try fixture()
            try await installed(f)
            let kept = f.model.saveSecret("example-lamps", key: "feedToken", value: "x")
            await f.model.waitForIdle()
            #expect(!kept)
            #expect(f.model.problem?.contains("at least") == true && f.secrets.accounts.isEmpty)
        }

        @Test func aPlainSettingIsSavedAndRefusedWhenItHoldsALineBreak() async throws {
            let f = try fixture()
            try await installed(f)
            f.model.savePlain("example-lamps", key: "storeID", value: "store 12")
            await f.model.waitForIdle()
            #expect(f.model.rows.first?.settings.first { $0.key == "storeID" }?.plainValue == "store 12")
            f.model.savePlain("example-lamps", key: "storeID", value: "a\nb")
            await f.model.waitForIdle()
            #expect(f.model.problem?.contains("line break") == true)
            #expect(f.model.rows.first?.settings.first { $0.key == "storeID" }?.plainValue == "store 12")
            f.model.savePlain("example-lamps", key: "storeID", value: "")
            await f.model.waitForIdle()
            #expect(f.model.rows.first?.settings.first { $0.key == "storeID" }?.isSet == false)
        }

        @Test func tighteningLowersTheEffectiveTermsAndRefusesALoosening() async throws {
            let f = try fixture()
            try await installed(f)
            f.model.tighten("example-lamps", TermsTightening.Request(noPhotos: true, refreshDays: 7))
            await f.model.waitForIdle()
            let row = try #require(f.model.rows.first)
            #expect(!row.terms.mayKeepPhotos && row.terms.refreshDays == 7 && row.manifestTerms.refreshDays == 30)
            f.model.tighten("example-lamps", TermsTightening.Request(refreshDays: 90))
            await f.model.waitForIdle()
            #expect(f.model.problem?.contains("would loosen") == true)
            #expect(f.model.rows.first?.terms.refreshDays == 7)
        }

        @Test func aTighteningThatDeletesStoredDataAsksFirst() async throws {
            let f = try fixture()
            try await installed(f)
            _ = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            let store = SuggestionStore(dataDirectory: f.data)
            let count = try store.products().count
            #expect(count > 0)
            f.model.tighten("example-lamps", TermsTightening.Request(noStore: true))
            await f.model.waitForIdle()
            let question = try #require(f.model.tighteningQuestion)
            #expect(question.words.contains("accepting deletes its \(count) stored listings"))
            let words = CatalogsModel.tighteningWords(question)
            #expect(words.hasPrefix("Accepting deletes") && words.contains("does not bring it back"))
            #expect(try store.products().count == count)
            #expect(f.model.rows.first?.terms.mayStoreProducts == true)
            f.model.cancelTighten()
            #expect(f.model.tighteningQuestion == nil)
            #expect(try store.products().count == count)
            f.model.tighten("example-lamps", TermsTightening.Request(noStore: true))
            await f.model.waitForIdle()
            f.model.confirmTighten()
            await f.model.waitForIdle()
            #expect(try store.products().isEmpty)
            #expect(f.model.rows.first?.terms.mayStoreProducts == false)
            #expect(f.model.runResults["example-lamps"]?.contains("Products are no longer kept") == true)
            #expect(CatalogsModel.clearWords.contains("does not bring back data"))
        }

        @Test func aQuestionAnsweredAfterAnotherTighteningChangesNothing() async throws {
            let f = try fixture()
            try await installed(f)
            _ = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            let store = SuggestionStore(dataDirectory: f.data)
            let count = try store.products().count
            f.model.tighten("example-lamps", TermsTightening.Request(noStore: true))
            await f.model.waitForIdle()
            #expect(f.model.tighteningQuestion != nil)
            // Meanwhile the terms are tightened another way, recorded at once.
            _ = try TermsTightening.record(
                TermsTightenings(showInApp: false), for: "example-lamps", plugins: PluginStore(dataDirectory: f.data),
                suggestions: store)
            f.model.confirmTighten()
            await f.model.waitForIdle()
            #expect(f.model.problem?.contains("tightened again") == true)
            #expect(try store.products().count == count)
            let record = try PluginStore(dataDirectory: f.data).readTrust().plugins["example-lamps"]
            #expect(record?.tightenings == TermsTightenings(showInApp: false))
        }

        @Test func removingNeedsConfirmationAndDeletesWhatThePluginOwns() async throws {
            let f = try fixture()
            try await installed(f)
            _ = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            await f.model.waitForIdle()
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            f.model.askRemove("example-lamps")
            #expect(f.model.removal?.id == "example-lamps")
            #expect(CatalogsModel.removalWords(try #require(f.model.removal)).contains("keep their data"))
            f.model.cancelRemove()
            #expect(f.model.removal == nil && f.model.rows.count == 1 && !f.secrets.accounts.isEmpty)
            f.model.askRemove("example-lamps")
            f.model.confirmRemove()
            // The removal runs off the main actor, so the call returns before it is done (decision 1592).
            #expect(f.model.rows.count == 1 && f.model.removed == nil)
            await f.model.waitForIdle()
            #expect(f.model.rows.isEmpty && f.secrets.accounts.isEmpty)
            #expect(f.model.removed?.contains("Removed Example Lamps") == true)
            #expect(
                !FileManager.default.fileExists(
                    atPath: SuggestionStore(dataDirectory: f.data).sourceFolder("example-lamps").path))
            #expect(PluginStore(dataDirectory: f.data).installedIDs().isEmpty)
        }

        /// While another writer holds the index, a removal waits off the main actor and its row starts nothing
        /// (decision 1592).
        @Test func aRemovalWaitsForTheIndexWithoutHoldingTheWindow() async throws {
            let f = try fixture()
            try await installed(f)
            let store = SuggestionStore(dataDirectory: f.data)
            try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
            let descriptor = open(store.lockFile.path, O_RDWR | O_CREAT, 0o600)
            #expect(descriptor >= 0 && flock(descriptor, LOCK_EX) == 0)
            f.model.askRemove("example-lamps")
            f.model.confirmRemove()
            #expect(f.model.removing == "example-lamps" && f.model.isBusy("example-lamps"))
            f.model.run("example-lamps")
            f.model.beginUpdate("example-lamps")
            f.model.askRemove("example-lamps")
            #expect(f.model.running.isEmpty && f.model.update == nil && f.model.removal == nil)
            #expect(f.model.rows.count == 1)
            close(descriptor)
            await f.model.waitForIdle()
            #expect(f.model.removing == nil && f.model.rows.isEmpty)
        }

        @Test func aFailedPreparationOfAnEarlierSourceNeverReplacesALaterOne() async throws {
            let f = try fixture()
            let empty = try temporaryDirectory()
            f.model.beginInstall(empty.path)
            f.model.beginInstall(f.folder.path)
            await f.model.waitForIdle()
            guard case .asking? = f.model.install?.phase else {
                Issue.record("expected the second source's summary, got \(String(describing: f.model.install))")
                return
            }
            #expect(f.model.install?.source == f.folder.path)
        }

        @Test func aPluginCannotBeRemovedWhileItRunsAndItsLateWriteIsRefused() async throws {
            let f = try fixture()
            try await installed(f)
            _ = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            await f.model.waitForIdle()
            f.model.run("example-lamps")
            #expect(f.model.running.contains("example-lamps"))
            f.model.askRemove("example-lamps")
            #expect(f.model.removal == nil && f.model.problem?.contains("Wait for the run") == true)
            await f.model.waitForIdle()
            f.model.askRemove("example-lamps")
            #expect(f.model.removal != nil)
            // While the question is up a run does not start.
            f.model.run("example-lamps")
            #expect(!f.model.running.contains("example-lamps"))
        }

        @Test func removingWithoutSecretServicesSaysWhy() async throws {
            let data = try temporaryDirectory()
            let scratch = try temporaryDirectory()
            let mock = plugin()
            let folder = try mock.write(in: scratch)
            let model = CatalogsModel(dataDirectory: data, services: nil, now: { Self.fetched })
            model.beginInstall(folder.path)
            await model.waitForIdle()
            model.confirmInstall()
            await model.waitForIdle()
            model.askRemove("example-lamps")
            model.confirmRemove()
            #expect(model.problem?.contains("nothing was removed") == true)
            #expect(model.rows.count == 1)
        }

        // MARK: Update… (decision 1033)

        /// Publishes a new version of the fixture's plugin where it was installed from.
        private func publish(_ f: Fixture, _ edit: (inout PluginManifest) -> Void) throws {
            var manifest = plugin().manifest
            edit(&manifest)
            try ContractCoding.encoder.encode(manifest).write(to: f.folder.appending(path: "plugin.json"))
        }

        @Test func anUpdateShowsWhatChangedAndChangesNothingUntilYes() async throws {
            let f = try fixture()
            try await installed(f)
            let trust = try Data(contentsOf: PluginStore(dataDirectory: f.data).trustFile)
            try publish(f) {
                $0.version = "1.1.0"
                $0.network.hosts.append("images.example.com")
            }
            f.model.beginUpdate("example-lamps")
            #expect(f.model.update?.phase == .preparing)
            await f.model.waitForIdle()
            guard case .asking(let lines, let blocked, let destructive, let confirm)? = f.model.update?.phase else {
                Issue.record("expected the summary, got \(String(describing: f.model.update))")
                return
            }
            // The CLI's words, and a destructive yes for the host it adds.
            #expect(lines.first == "Example Lamps 1.0.0 -> 1.1.0 (id example-lamps, tier 1)")
            #expect(lines.contains("  hosts added: images.example.com"))
            #expect(!blocked && destructive && confirm == "Accept and Update")
            #expect(try Data(contentsOf: PluginStore(dataDirectory: f.data).trustFile) == trust)
            #expect(f.model.rows.first?.version == "1.0.0")
            f.model.confirmUpdate()
            #expect(f.model.update?.phase == .applying)
            await f.model.waitForIdle()
            guard case .done(let words)? = f.model.update?.phase else {
                Issue.record("expected the outcome, got \(String(describing: f.model.update))")
                return
            }
            #expect(words.first == "Updated Example Lamps to 1.1.0.")
            #expect(f.model.runResults["example-lamps"]?.hasPrefix("Updated Example Lamps to 1.1.0.") == true)
            #expect(f.model.rows.first?.version == "1.1.0" && f.model.rows.first?.intact == true)
            f.model.cancelUpdate()
            #expect(f.model.update == nil)
        }

        @Test func cancelingAnUpdateRemovesTheStagedCopy() async throws {
            let f = try fixture()
            try await installed(f)
            try publish(f) { $0.version = "1.2.0" }
            f.model.beginUpdate("example-lamps")
            await f.model.waitForIdle()
            guard case .asking(_, _, let destructive, let confirm)? = f.model.update?.phase else {
                Issue.record("expected the summary, got \(String(describing: f.model.update))")
                return
            }
            #expect(!destructive && confirm == "Update")
            f.model.cancelUpdate()
            let root = PluginStore(dataDirectory: f.data).root
            let left = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            #expect(left.filter { $0.hasPrefix(".staging-") || $0.hasPrefix(".incoming-") }.isEmpty, "\(left)")
            #expect(try PluginStore(dataDirectory: f.data).verify("example-lamps").manifest.version == "1.0.0")
        }

        @Test func anUnchangedUpdateSaysSoWithoutAsking() async throws {
            let f = try fixture()
            try await installed(f)
            f.model.beginUpdate("example-lamps")
            await f.model.waitForIdle()
            guard case .done(let words)? = f.model.update?.phase else {
                Issue.record("expected the outcome, got \(String(describing: f.model.update))")
                return
            }
            #expect(words == ["Nothing changed: Example Lamps 1.0.0 is as you accepted it."])
        }

        @Test func anUpdateThatDeletesStoredDataAsksWithADestructiveButton() async throws {
            let f = try fixture()
            try await installed(f)
            _ = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            #expect(try !SuggestionStore(dataDirectory: f.data).products().isEmpty)
            try publish(f) {
                $0.version = "1.1.0"
                $0.terms.mayStoreProducts = false
            }
            f.model.beginUpdate("example-lamps")
            await f.model.waitForIdle()
            guard case .asking(let lines, _, let destructive, let confirm)? = f.model.update?.phase else {
                Issue.record("expected the summary, got \(String(describing: f.model.update))")
                return
            }
            #expect(destructive && confirm == "Delete and Update")
            #expect(lines.contains { $0.contains("accepting deletes its") })
            #expect(try !SuggestionStore(dataDirectory: f.data).products().isEmpty)
            f.model.confirmUpdate()
            await f.model.waitForIdle()
            #expect(try SuggestionStore(dataDirectory: f.data).products().isEmpty)
        }

        @Test func anUpdateWhileTheCopyIsLockedIsRefusedAsBusy() async throws {
            let f = try fixture()
            try await installed(f)
            try publish(f) { $0.version = "1.1.0" }
            f.model.beginUpdate("example-lamps")
            await f.model.waitForIdle()
            let held = try PluginStore(dataDirectory: f.data).lockPlugin("example-lamps")
            f.model.confirmUpdate()
            await f.model.waitForIdle()
            held.release()
            guard case .failed(let why)? = f.model.update?.phase else {
                Issue.record("expected the refusal, got \(String(describing: f.model.update))")
                return
            }
            #expect(why == "Example Lamps is running or being updated elsewhere; update it when that ends.")
            #expect(try PluginStore(dataDirectory: f.data).verify("example-lamps").manifest.version == "1.0.0")
        }

        /// Waits, at most 10 s, for `condition`.
        private func until(_ condition: @MainActor () -> Bool) async throws {
            for _ in 0..<1_000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
            #expect(condition())
        }

        /// An update that ends after its sheet closed leaves the next plugin's review as it was (decision 1979).
        @Test func anUpdateThatEndsLateLeavesTheNextReviewAlone() async throws {
            let f = try fixture()
            try await installed(f)
            _ = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            f.model.run("example-lamps")
            await f.model.waitForIdle()
            let other = MockCatalogPlugin(id: "example-chairs", name: "Example Chairs")
            let otherFolder = try other.write(in: try temporaryDirectory())
            f.model.beginInstall(otherFolder.path)
            await f.model.waitForIdle()
            f.model.confirmInstall()
            await f.model.waitForIdle()
            #expect(f.model.rows.count == 2)
            try publish(f) {
                $0.version = "1.1.0"
                $0.terms.mayStoreProducts = false
            }
            var manifest = other.manifest
            manifest.version = "1.1.0"
            try ContractCoding.encoder.encode(manifest).write(to: otherFolder.appending(path: "plugin.json"))

            // The first update waits for the index another writer holds.
            f.model.beginUpdate("example-lamps")
            await f.model.waitForIdle()
            let store = SuggestionStore(dataDirectory: f.data)
            let descriptor = open(store.lockFile.path, O_RDWR | O_CREAT, 0o600)
            #expect(descriptor >= 0 && flock(descriptor, LOCK_EX) == 0)
            f.model.confirmUpdate()
            #expect(f.model.update?.phase == .applying)
            f.model.cancelUpdate()
            f.model.beginUpdate("example-chairs")
            try await until { if case .asking? = f.model.update?.phase { true } else { false } }
            #expect(f.model.runResults["example-lamps"]?.hasPrefix("Updated") != true)
            close(descriptor)
            try await until { f.model.runResults["example-lamps"]?.hasPrefix("Updated") == true }

            #expect(f.model.update?.id == "example-chairs")
            f.model.confirmUpdate()
            #expect(f.model.update?.phase == .applying)
            await f.model.waitForIdle()
            #expect(f.model.rows.first { $0.id == "example-chairs" }?.version == "1.1.0")
        }

        @Test func anUpdateIsRefusedWhileThePaneRunsThePlugin() async throws {
            let f = try fixture()
            try await installed(f)
            _ = f.model.saveSecret("example-lamps", key: "feedToken", value: "a-made-up-token-value")
            f.model.run("example-lamps")
            f.model.beginUpdate("example-lamps")
            #expect(f.model.update?.phase == .failed("Example Lamps is running; update it when the run ends."))
            await f.model.waitForIdle()
        }

        @Test func aProgramPluginsUpdateIsRefusedWhileNoProgramHostIsBound() async throws {
            let data = try temporaryDirectory()
            let installer = PluginInstaller(
                store: PluginStore(dataDirectory: data), fetcher: StandInSourceFetcher(), now: { Self.fetched },
                programs: StandInProgramHost())
            _ = try installer.accept(
                try await installer.prepare(.folder(repoRoot.appending(path: "Fixtures/plugins/example-sh-api"))))
            let model = CatalogsModel(
                dataDirectory: data,
                services: PluginServices(transport: StandInTransport(), secrets: InMemoryPluginSecrets()),
                now: { Self.fetched }, sleep: { _ in })
            await model.waitForIdle()
            let id = try #require(model.rows.first?.id)
            model.beginUpdate(id)
            await model.waitForIdle()
            guard case .failed(let why)? = model.update?.phase else {
                Issue.record("expected the refusal, got \(String(describing: model.update))")
                return
            }
            #expect(why.contains("runs no program plugin yet") && why.contains("atelier plugins update \(id)"))
        }
    }
#endif
