import Testing

/// The suites whose tests run stand-in CLIs as subprocesses, run one test at a time across all of them.
///
/// `ProcessGroups` is shared by every test in the test process, and an interruptible command now ends only the groups
/// of its own scope (decisions-log entry 197), so no test's `terminateAll` reaches another's stand-in. The suites still
/// run one test at a time, since `StandInInterruptTests` sends SIGINT to the whole test process. `.serialized` on this
/// parent applies to every suite nested in it.
@Suite(.serialized) enum StandInCLISuites {}
