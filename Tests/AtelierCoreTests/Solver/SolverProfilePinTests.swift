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
    /// `SolverFixtures.small`, seed 1.
    static let pinned: [String: [String: UInt64]] =
        SolverFixtures.isOptimized
        ? [
            "living-dining-open--dinner-party-hosts": [
                "japandi": 0xe195_1fcb_3cd5_a14c
            ],
            "living-dining-open--everyday-open-plan": [
                "japandi": 0xa6e5_3760_a772_0bab,
                "mid-century-modern": 0x99ad_f575_74d9_3811,
                "eclectic-bohemian": 0xc59a_60f8_bceb_5902,
            ],
            "living-l-shaped--fireplace-gathering": [
                "japandi": 0x3d6f_d726_7b12_f5cd,
                "mid-century-modern": 0x34f0_6f3e_697a_7c77,
                "eclectic-bohemian": 0x67bc_8394_3e1f_6682,
            ],
            "living-l-shaped--tv-and-reading-corner": [
                "japandi": 0x2258_18df_c041_91de
            ],
            "living-narrow--game-night": [
                "japandi": 0x1785_9438_5fb2_12d4
            ],
            "living-narrow--long-and-lean": [
                "japandi": 0x5391_d004_be5b_43b9
            ],
            "living-rect--family-movie-nights": [
                "japandi": 0x42dc_185f_f42e_0465,
                "mid-century-modern": 0x7103_8d3c_8e3f_abea,
                "eclectic-bohemian": 0x261e_24d2_7906_c8d2,
            ],
            "living-rect--keeping-the-sofa": [
                "japandi": 0xd8ae_d447_c416_4e5f
            ],
        ]
        : [
            "living-rect--keeping-the-sofa": [
                "japandi": 0x03d3_e65f_b04d_e9ed,
                "mid-century-modern": 0xd7fd_fec3_f906_fe5d,
                "eclectic-bohemian": 0x7f6a_5357_9d1a_e7fe,
            ],
            "office-small--keeping-the-desk": [
                "japandi": 0xc8c0_fb26_d74c_822d,
                "mid-century-modern": 0x635f_d4d1_a45b_bdf5,
                "eclectic-bohemian": 0xb700_a0df_40b0_4659,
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
