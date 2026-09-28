/// Model answers for tests, as JSON a `ScriptedLanguageModel` returns.
public enum ScriptedProposals {
    /// A `LayoutProposal` for the `living-rect` fixture that passes every hard rule: a sofa facing a TV on a stand,
    /// with a coffee table and a rug, in one media zone.
    public static let livingRect = """
        {"zones": [{"id": "zone-media", "purpose": "media", "focalKind": "item", "focalID": "tv-1", "focalOffset": 0}],
         "items": [
          {"id": "sofa-1", "kind": "sofa", "name": "Sofa", "width": 2.2, "depth": 0.95, "height": 0.85,
           "x": 1.8, "z": 4.405, "yawDegrees": 180, "elevation": 0, "mount": "floor", "zoneID": "zone-media",
           "rationale": "Against the far wall, facing the TV."},
          {"id": "tv-stand-1", "kind": "tvStand", "name": "TV stand", "width": 1.8, "depth": 0.45, "height": 0.55,
           "x": 1.8, "z": 0.225, "yawDegrees": 0, "elevation": 0, "mount": "floor", "zoneID": "zone-media",
           "rationale": "Anchors the TV."},
          {"id": "tv-1", "kind": "tv", "name": "TV", "width": 1.65, "depth": 0.08, "height": 0.95,
           "x": 1.8, "z": 0.25, "yawDegrees": 0, "elevation": 0.55, "mount": "surface", "zoneID": "zone-media",
           "rationale": "The focal point."},
          {"id": "coffee-table-1", "kind": "coffeeTable", "name": "Coffee table", "width": 1.2, "depth": 0.6,
           "height": 0.43, "x": 1.8, "z": 3.2, "yawDegrees": 180, "elevation": 0, "mount": "floor",
           "zoneID": "zone-media", "rationale": "Within reach of the sofa."},
          {"id": "rug-1", "kind": "rug", "name": "Rug", "width": 3.1, "depth": 2.2, "height": 0.01,
           "x": 2.05, "z": 3.1, "yawDegrees": 0, "elevation": 0, "mount": "floor", "zoneID": "zone-media",
           "rationale": "Anchors the group."}],
         "styleName": "Warm minimal",
         "palette": [{"role": "dominant", "name": "Oat", "hex": "#E8DCC8"},
                     {"role": "secondary", "name": "Walnut", "hex": "#5C4033"},
                     {"role": "accent", "name": "Rust", "hex": "#B7410E"}],
         "materials": ["oak", "linen"], "lightingNotes": ["Ceiling light", "Lamp by the sofa", "Picture light"],
         "rationale": "A simple media room."}
        """
}
