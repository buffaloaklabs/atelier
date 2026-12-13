import Foundation
import Testing

@testable import AtelierCore

/// The solves under three of the shipped profiles, pinned to their outputs at `b1e742f`, beside the no-profile pins of
/// `SolverProfileTests.noProfileSolveIsByteIdentical`: a change to the search under a profile shows here (decision 348).
struct SolverProfilePinTests {
    /// The eight fixture intents whose layouts hold a main group, a conversation or media zone with a focal point.
    static let mainGroupCases = [
        "living-dining-open--dinner-party-hosts", "living-dining-open--everyday-open-plan",
        "living-l-shaped--fireplace-gathering", "living-l-shaped--tv-and-reading-corner", "living-narrow--game-night",
        "living-narrow--long-and-lean", "living-rect--family-movie-nights", "living-rect--keeping-the-sofa",
    ]

    /// The style-sample cases (decision 284) whose layouts hold a main group.
    static let styleMainGroupCases = [
        "living-rect--family-movie-nights", "living-l-shaped--fireplace-gathering",
        "living-dining-open--everyday-open-plan",
    ]

    /// The pinned solves: in a release build every case with a main group under `japandi`, and the three style rooms
    /// with one under `mid-century-modern` and `eclectic-bohemian`; in a debug build the three small intents under all
    /// three, of which only `keeping-the-sofa` holds a main group.
    static let pinnedCases: [(String, String)] =
        SolverFixtures.isOptimized
        ? mainGroupCases.map { ($0, "japandi") }
            + styleMainGroupCases.flatMap { [($0, "mid-century-modern"), ($0, "eclectic-bohemian")] }
        : SolverFixtures.names.flatMap { name in
            ["japandi", "mid-century-modern", "eclectic-bohemian"].map { (name, $0) }
        }

    /// The digests (`SolverProfileTests.digest`) of the encoded outputs of `pinnedCases`, measured at `b1e742f`
    /// and unchanged on `main` at `a8c9609`: in a release build with `SolverFixtures.options`, in a debug build with
    /// `SolverFixtures.small`, seed 1. Decision 850, every size at the lowest height under a profile that leans low
    /// (all three pinned profiles do), changed every release output, and in a debug build `keeping-the-desk` under all
    /// three and `keeping-the-sofa` under `eclectic-bohemian`.
    static let pinned: [String: [String: UInt64]] =
        SolverFixtures.isOptimized
        ? [
            "living-dining-open--dinner-party-hosts": [
                "japandi": 0x83aa_eb4a_474c_f7e9
            ],
            "living-dining-open--everyday-open-plan": [
                "japandi": 0xc691_4796_da7e_5aac,
                "mid-century-modern": 0x4f10_f6a3_85a0_dbbb,
                "eclectic-bohemian": 0x8ce7_b045_43ce_fd08,
            ],
            "living-l-shaped--fireplace-gathering": [
                "japandi": 0xf85c_27b1_4bd0_ba5d,
                "mid-century-modern": 0xf0ba_9e2f_d100_9787,
                "eclectic-bohemian": 0xdffd_e7fc_6322_4575,
            ],
            "living-l-shaped--tv-and-reading-corner": [
                "japandi": 0xa8d9_7235_8b6a_a777
            ],
            "living-narrow--game-night": [
                "japandi": 0x7d57_631e_cbcc_a7dc
            ],
            "living-narrow--long-and-lean": [
                "japandi": 0x2ba1_52a7_8922_6498
            ],
            "living-rect--family-movie-nights": [
                "japandi": 0x4213_8b1b_b135_ab91,
                "mid-century-modern": 0x4cd2_e35c_b0f7_f79e,
                "eclectic-bohemian": 0xe021_a38a_9fc8_a470,
            ],
            "living-rect--keeping-the-sofa": [
                "japandi": 0x1ee3_8871_4beb_f782
            ],
        ]
        : [
            "living-rect--keeping-the-sofa": [
                "japandi": 0x03d3_e65f_b04d_e9ed,
                "mid-century-modern": 0xd7fd_fec3_f906_fe5d,
                "eclectic-bohemian": 0x00fa_436e_1168_2fef,
            ],
            "office-small--keeping-the-desk": [
                "japandi": 0xa537_7ef3_15dd_8a91,
                "mid-century-modern": 0x5b8a_63b6_35b3_a67f,
                "eclectic-bohemian": 0x0905_008c_4442_282b,
            ],
            "office-small--video-calls": [
                "japandi": 0x56b5_2136_4d75_b9a1,
                "mid-century-modern": 0xc6c7_7327_e756_f1f9,
                "eclectic-bohemian": 0x5fca_7319_d058_a364,
            ],
        ]

    /// Under `japandi`, `mid-century-modern` and `eclectic-bohemian`, each pinned case solves to the output it had at
    /// `b1e742f`. A digest that changes needs a reason, as `noProfileSolveIsByteIdentical`'s do.
    @Test(arguments: SolverProfilePinTests.pinnedCases)
    func shippedProfilesSolveAsBefore(case name: String, profile id: String) async throws {
        let playbook = try Playbook.load(from: PlaybookTestSupport.repositoryPlaybook)
        var input = try SolverFixtures.input(
            name, options: SolverFixtures.isOptimized ? SolverFixtures.options : SolverFixtures.small)
        input.profile = try #require(playbook.profile(id: id))
        let data = try ContractCoding.encoder.encode(await LayoutSolver.solve(input))
        #expect(
            SolverProfileTests.digest(data) == Self.pinned[name]?[id],
            "\(name) \(id): \(String(SolverProfileTests.digest(data), radix: 16))")
    }
}
