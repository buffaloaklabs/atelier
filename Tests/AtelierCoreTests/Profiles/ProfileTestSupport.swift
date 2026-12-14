import AtelierCore
import Foundation

/// Design profiles built in code for the tests, so no test depends on the shipped playbook.
enum ProfileTestSupport {
    /// One source, two tendencies, and one entry in each guidance section.
    static func sample() -> DesignProfile {
        profile(
            sources: [
                ProfileSource(id: "made-up-book", citation: "A Made-Up Book on Rooms, chapter 2", checked: .source)
            ],
            tendencies: [
                Tendency(measure: .openFloor, minimum: 0.6, maximum: nil),
                Tendency(measure: .plants, minimum: 1, maximum: 2),
            ],
            arrangement: [
                GuidanceEntry(text: "Float the sofa so the group faces the window.", sourceID: "made-up-book")
            ],
            avoid: [GuidanceEntry(text: "A rug that stops short of the front legs.", sourceID: nil)])
    }

    /// A style profile with the given parts and plain defaults for the rest.
    static func profile(
        id: String = "test-style",
        kind: DesignProfile.Kind = .style,
        living: Bool? = nil,
        sources: [ProfileSource] = [],
        tendencies: [Tendency] = [],
        allowsRugsOffDirections: Bool = false,
        allowsAngledFurniture: Bool = false,
        palette: [NamedColor] = [NamedColor(name: "Warm white", hex: "#F4EFE6")],
        arrangement: [GuidanceEntry] = [],
        avoid: [GuidanceEntry] = [],
        coveringGuidance: [GuidanceEntry]? = nil
    ) -> DesignProfile {
        DesignProfile(
            id: id,
            title: "Test style",
            kind: kind,
            summary: "A made-up style for the tests.",
            version: 1,
            living: living,
            sources: sources,
            tendencies: tendencies,
            allowsRugsOffDirections: allowsRugsOffDirections,
            allowsAngledFurniture: allowsAngledFurniture,
            selection: ProfileSelection(favoredKinds: [.armchair], avoidedKinds: [.sectional], heightBias: .low),
            palette: palette,
            materials: ["oak", "linen"],
            arrangement: arrangement,
            avoid: avoid,
            coveringGuidance: coveringGuidance)
    }

    /// A profile file: the sample's front matter as YAML, then `body`.
    static func file(frontMatter: String = sampleFrontMatter, body: String = sampleBody) -> String {
        "---\n" + frontMatter + "---\n" + body
    }

    static let sampleFrontMatter = """
        schemaVersion: 1
        id: test-style
        title: Test style
        kind: style
        summary: A made-up style for the tests.
        version: 1
        sources:
          - id: made-up-book
            citation: "A Made-Up Book on Rooms, chapter 2"
            checked: source
        tendencies:
          - measure: openFloor
            minimum: 0.6
          - measure: plants
            minimum: 1
            maximum: 2
        allowsRugsOffDirections: false
        allowsAngledFurniture: false
        selection:
          favoredKinds: [armchair]
          avoidedKinds: [sectional]
          heightBias: low
        palette:
          - name: Warm white
            hex: "#F4EFE6"
        materials: [oak, linen]

        """

    static let sampleBody = """

        # Test style

        Some prose about the style, which the parser does not read.

        ## Arrangement

        - Float the sofa so the group faces the window. (source: made-up-book)

        ## Avoid

        - A rug that stops short of the front legs. (unsourced)

        """
}
