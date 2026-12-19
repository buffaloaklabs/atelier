import Foundation

/// The limits no manifest may raise, and the defaults a manifest that names none takes (decisions 915 and 916). The
/// host enforces them; a manifest that asks for more is refused at install.
public enum PluginCeilings {
    /// The most requests a second a plugin may make.
    public static let requestsPerSecond = 10.0
    /// The most bytes one response may hold.
    public static let maxBytes: Int64 = 1_000_000_000
    /// The longest a request may take, in seconds.
    public static let timeoutSeconds = 30.0
    /// The largest JSON or XML response that is parsed into a tree, apart from `maxBytes` (decision 948).
    public static let maxDocumentBytes: Int64 = 64 * 1024 * 1024
    /// The most records one run may read.
    public static let maxRecords = 1_000_000

    /// The most pages a feed's pagination may read.
    public static let maxFeedPages = 1_000
    /// The most requests a page crawl may make, sitemaps included.
    public static let maxCrawledPages = 2_000
    /// The longest a run may take, in seconds, across all its requests.
    public static let maxRunSeconds = 3_600.0

    public static let defaultRequestsPerSecond = 1.0
    public static let defaultMaxBytes: Int64 = 200_000_000
    public static let defaultMaxRecords = 50_000
    public static let defaultTimeoutSeconds = 30.0

    /// A pattern is matched against at most this many characters of a cell.
    public static let patternInputLimit = 1_000
    /// The longest a pattern may be.
    public static let patternLength = 200
    /// The most redirects one request may follow.
    public static let maximumRedirects = 5

    // MARK: A program's limits (decisions 960 and 963)

    /// The CPU time a program may use, in seconds (`RLIMIT_CPU`).
    public static let programCPUSeconds = 600
    /// The largest file a program may write, in bytes (`RLIMIT_FSIZE`).
    public static let programFileBytes: Int64 = 64 * 1024 * 1024
    /// The most files a program may have open (`RLIMIT_NOFILE`).
    public static let programOpenFiles = 64
    /// The most resident memory a program and its children may hold together, in bytes.
    public static let programMemoryBytes: Int64 = 1024 * 1024 * 1024
    /// The most bytes the scratch folder may hold.
    public static let programScratchBytes: Int64 = 512 * 1024 * 1024
    /// The longest a program may take to say `hello`, in seconds.
    public static let helloSeconds = 10.0
    /// The longest `check` may take, in seconds.
    public static let checkSeconds = 60.0
    /// The longest a `read` may go without a message from the program, in seconds, not counting a fetch the host is
    /// making for it.
    public static let silenceSeconds = 120.0
    /// How long the host waits after `cancel`, and again after SIGTERM, before the next step, in seconds.
    public static let cancelGraceSeconds = 5.0
    /// The deadline of the last `cancel` or `shutdown` line, which ignores the task's cancellation.
    public static let politeWriteSeconds = 1.0
    /// The largest response body the host sends a program, in bytes, whatever the manifest's `network.maxBytes` says: a
    /// program's limit is the smaller of the two (decision 1150). A host line holds at most
    /// `ProgramProtocol.maximumHostLine`, room for this many bytes as base64.
    public static let programResponseBytes = 8 * 1024 * 1024
    /// The most lines of a program's standard error kept, and the most bytes read of it.
    public static let programErrorLines = 20
    public static let programErrorBytes = 64 * 1024
    /// The most fetches a program may ask for in a run, and the most bytes the host sends it in answers; a run that
    /// reaches either ends incomplete (decision 970).
    public static let programMaxFetches = 10_000
    public static let programMaxResponseBytes = 2_000_000_000
    /// The most `progress`, `problem`, `state` and `error` messages in a run.
    public static let programMaxNoiseMessages = 10_000
    /// The most output the host holds unread, in lines and bytes (decision 970).
    public static let programMaxQueuedLines = 1_024
    public static let programMaxQueuedBytes = 16 * 1024 * 1024
    /// The largest state file the host keeps for a program between runs, in bytes; a larger or unreadable one is
    /// ignored, and the next run starts a new pass (decision 1151).
    public static let programStateFileBytes = 64 * 1024
    /// The most addresses a run under `automatedAccess: feed` remembers from the feed's answers (decision 1153).
    public static let programGivenAddresses = 200_000
    /// The most files and folders a scratch folder may hold.
    public static let programScratchEntries = 100_000
}
