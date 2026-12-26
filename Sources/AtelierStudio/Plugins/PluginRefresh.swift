import AtelierCore
import Foundation

/// Which installed plugins `atelier plugins refresh` runs (decision 995): each plugin whose catalog is due under its
/// own terms, so the owner can keep every source fresh with one command and no scheduler.
public enum PluginRefresh {
    public enum Verdict: Sendable, Equatable {
        /// Run it, and why.
        case due(String)
        /// Leave it, and until when it stays fresh.
        case notDue(String)
        /// It cannot run until the owner acts, and what to do.
        case cannot(String)
    }

    /// A plugin is due when it was never run, its last fetch time is unknown, or its listings expire within a day
    /// under its effective `refreshDays`, or it is a program partway through a pass; one whose terms set no refresh limit
    /// is due only with `all`. A plugin that
    /// changed since it was accepted, lacks a required setting, or whose terms keep no products or allow no automated
    /// access cannot run, whatever `all` says.
    public static func verdict(_ plugin: PluginSummary, now: Date, all: Bool) -> Verdict {
        if !plugin.intact {
            return .cannot("it changed since you accepted it; run `atelier plugins update \(plugin.id)`")
        }
        if let key = plugin.missingSettings.first {
            return .cannot("set \(key) first with `atelier plugins set \(plugin.id) \(key)`")
        }
        if plugin.readsSentPages { return .cannot("it reads only the pages you send, and fetches nothing") }
        if !plugin.terms.mayStoreProducts { return .cannot("its terms do not allow keeping its products") }
        if plugin.terms.automatedAccess == .none { return .cannot("its terms do not allow automated access") }
        if plugin.crawlsPages && plugin.terms.automatedAccess != .allowed {
            return .cannot("reading its pages is a crawl, which its terms in force do not allow")
        }
        if plugin.lacksFeedAddress {
            return .cannot("its terms allow only its feed, and its program names no feed address")
        }
        if all { return .due("every plugin was asked for") }
        // A program partway through a pass runs again until the pass ends (decision 1151).
        if plugin.midPass { return .due("it is partway through a pass") }
        guard let run = plugin.lastRun else { return .due("it was never run") }
        // A run cut short wrote a newer file but indexed nothing, so the listings of the last complete run still age.
        if !run.complete { return .due("its last run was incomplete") }
        guard let fetched = run.fetchedAt else { return .due("its last fetch time is unknown") }
        guard let days = plugin.terms.refreshDays else { return .notDue("its terms set no refresh limit") }
        let expires = fetched.addingTimeInterval(Double(days) * 86_400)
        if now.addingTimeInterval(86_400) >= expires {
            return .due(now >= expires ? "its catalog is out of date" : "its catalog goes out of date within a day")
        }
        return .notDue("fresh until \(ISO8601DateFormatter().string(from: expires))")
    }
}

extension PluginRefresh {
    /// The most runs one refresh gives a plugin (decision 1161): a program partway through a pass is run again until the
    /// pass ends, at most this many times, so one refresh cannot run a pass that never ends for ever.
    public static let maximumPassRuns = 8

    /// What one refresh did with one plugin: each run's summary, in order, and why it stopped.
    public struct PassRuns: Sendable, Equatable {
        public enum Stop: Sendable, Equatable {
            /// No pass is under way after the last run: it ended, or the plugin was never partway through one.
            case finished
            /// A run failed, with its error.
            case failed(PluginRunError)
            /// A run made no progress: its cursor came back unchanged, or it sent nothing.
            case noProgress
            /// `maximumPassRuns` runs were made and the pass is still under way.
            case runLimit
        }

        public var runs: [PluginRunSummary]
        public var stop: Stop

        /// The run that ended the refresh of this plugin, whose catalog is indexed when it is complete.
        public var last: PluginRunSummary? { runs.last }
    }

    /// Runs one plugin for a refresh (decision 1161): once, and again while the run leaves a program's pass under way
    /// having moved its cursor and sent something, at most `maximumRuns` times. Each run is `run`, which takes and
    /// releases the plugin's lock as `plugins run` does; `pause` comes between two runs, so the next run's first
    /// request keeps the plugin's pace and its catalog file falls in a later second.
    public static func runPass(
        maximumRuns: Int = maximumPassRuns, pause: @Sendable () async -> Void,
        run: @Sendable () async throws(PluginRunError) -> PluginRunSummary
    ) async -> PassRuns {
        var runs: [PluginRunSummary] = []
        for count in 1...max(1, maximumRuns) {
            if count > 1 { await pause() }
            let summary: PluginRunSummary
            do { summary = try await run() } catch { return PassRuns(runs: runs, stop: .failed(error)) }
            runs.append(summary)
            guard let after = summary.passCursorAfter else { return PassRuns(runs: runs, stop: .finished) }
            if after == summary.passCursorBefore || summary.sent == 0 {
                return PassRuns(runs: runs, stop: .noProgress)
            }
        }
        return PassRuns(runs: runs, stop: .runLimit)
    }

    /// The wait between two runs of a pass: one request interval at the plugin's pace, and at least a second, since a
    /// catalog file is named by its second.
    public static func pauseBetweenRuns(requestsPerSecond: Double) -> Duration {
        .seconds(max(1, 1 / max(requestsPerSecond, 0.001)))
    }
}
