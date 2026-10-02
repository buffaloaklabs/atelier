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

extension ScriptedProposals {
    /// An `IntentProposal` for the `living-rect` fixture: a media zone facing a TV on a stand against a wall, a sofa
    /// facing it, a coffee table in front of the sofa, a rug under both, a floor lamp beside the sofa and a ceiling
    /// light.
    public static let livingRectIntent = """
        {"zones": [{"id": "media", "purpose": "media", "focalKind": "item", "focalID": "tv-1", "focalOffset": 0}],
         "items": [
          {"id": "tv-stand-1", "kind": "tvStand", "zoneID": "media", "minimumWidth": 1.5, "maximumWidth": 1.8,
           "minimumDepth": 0.4, "maximumDepth": 0.5, "minimumHeight": 0.5, "maximumHeight": 0.6,
           "required": true, "isAnchor": true, "mount": "floor"},
          {"id": "tv-1", "kind": "tv", "zoneID": "media", "minimumWidth": 1.1, "maximumWidth": 1.45,
           "minimumDepth": 0.05, "maximumDepth": 0.1, "minimumHeight": 0.65, "maximumHeight": 0.85,
           "required": true, "isAnchor": false, "mount": "surface"},
          {"id": "sofa-1", "kind": "sofa", "zoneID": "media", "minimumWidth": 2.0, "maximumWidth": 2.3,
           "minimumDepth": 0.85, "maximumDepth": 1.0, "minimumHeight": 0.75, "maximumHeight": 0.9,
           "required": true, "isAnchor": true, "mount": "floor"},
          {"id": "coffee-table-1", "kind": "coffeeTable", "zoneID": "media", "minimumWidth": 1.0, "maximumWidth": 1.3,
           "minimumDepth": 0.5, "maximumDepth": 0.7, "minimumHeight": 0.4, "maximumHeight": 0.46,
           "required": true, "isAnchor": false, "mount": "floor"},
          {"id": "rug-1", "kind": "rug", "zoneID": "media", "minimumWidth": 2.4, "maximumWidth": 3.1,
           "minimumDepth": 1.8, "maximumDepth": 2.4, "minimumHeight": 0.005, "maximumHeight": 0.015,
           "required": true, "isAnchor": false, "mount": "floor"},
          {"id": "floor-lamp-1", "kind": "floorLamp", "zoneID": "media", "minimumWidth": 0.3, "maximumWidth": 0.4,
           "minimumDepth": 0.3, "maximumDepth": 0.4, "minimumHeight": 1.5, "maximumHeight": 1.7,
           "required": false, "isAnchor": false, "mount": "floor"},
          {"id": "ceiling-light-1", "kind": "ceilingLight", "zoneID": "media", "minimumWidth": 0.4,
           "maximumWidth": 0.6, "minimumDepth": 0.4, "maximumDepth": 0.6, "minimumHeight": 0.1, "maximumHeight": 0.2,
           "required": false, "isAnchor": false, "mount": "surface"}],
         "relations": [
          {"kind": "againstWall", "item": "tv-stand-1", "items": [], "target": "", "targetKind": "none",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "centeredOn", "item": "tv-1", "items": [], "target": "tv-stand-1", "targetKind": "item",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "facesFocalPoint", "item": "sofa-1", "items": [], "target": "", "targetKind": "none",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "inFrontOf", "item": "coffee-table-1", "items": [], "target": "sofa-1", "targetKind": "item",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "onRug", "item": "", "items": ["sofa-1"], "target": "rug-1", "targetKind": "item",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "front"},
          {"kind": "onRug", "item": "", "items": ["coffee-table-1"], "target": "rug-1", "targetKind": "item",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "beside", "item": "floor-lamp-1", "items": [], "target": "sofa-1", "targetKind": "item",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"}],
         "styleName": "Warm minimal",
         "rationale": "A media room built on a sofa looking straight at the TV."}
        """

    /// An `IntentProposal` for the `office-small` fixture that the solver places quickly: a desk against a wall with
    /// its chair seated at it, a bookshelf against a wall, a lamp on the desk and a ceiling light, in one work zone.
    public static let officeSmallIntent = """
        {"zones": [{"id": "work", "purpose": "work", "focalKind": "none", "focalID": "", "focalOffset": 0}],
         "items": [
          {"id": "desk-1", "kind": "desk", "zoneID": "work", "minimumWidth": 1.0, "maximumWidth": 1.4,
           "minimumDepth": 0.55, "maximumDepth": 0.7, "minimumHeight": 0.72, "maximumHeight": 0.76,
           "required": true, "isAnchor": true, "mount": "floor"},
          {"id": "desk-chair-1", "kind": "deskChair", "zoneID": "work", "minimumWidth": 0.55, "maximumWidth": 0.65,
           "minimumDepth": 0.55, "maximumDepth": 0.65, "minimumHeight": 0.9, "maximumHeight": 1.1,
           "required": true, "isAnchor": false, "mount": "floor"},
          {"id": "bookshelf-1", "kind": "bookshelf", "zoneID": "work", "minimumWidth": 0.8, "maximumWidth": 1.0,
           "minimumDepth": 0.3, "maximumDepth": 0.38, "minimumHeight": 1.6, "maximumHeight": 1.9,
           "required": true, "isAnchor": false, "mount": "floor"},
          {"id": "table-lamp-1", "kind": "tableLamp", "zoneID": "work", "minimumWidth": 0.25, "maximumWidth": 0.35,
           "minimumDepth": 0.25, "maximumDepth": 0.35, "minimumHeight": 0.45, "maximumHeight": 0.6,
           "required": true, "isAnchor": false, "mount": "surface"},
          {"id": "ceiling-light-1", "kind": "ceilingLight", "zoneID": "work", "minimumWidth": 0.4,
           "maximumWidth": 0.6, "minimumDepth": 0.4, "maximumDepth": 0.6, "minimumHeight": 0.1, "maximumHeight": 0.2,
           "required": false, "isAnchor": false, "mount": "surface"}],
         "relations": [
          {"kind": "againstWall", "item": "desk-1", "items": [], "target": "", "targetKind": "none",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "seatedAt", "item": "desk-chair-1", "items": [], "target": "desk-1", "targetKind": "item",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "againstWall", "item": "bookshelf-1", "items": [], "target": "", "targetKind": "none",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "centeredOn", "item": "table-lamp-1", "items": [], "target": "desk-1", "targetKind": "item",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"}],
         "styleName": "Quiet study",
         "rationale": "A desk against a wall with its chair, books within reach and light on the desk."}
        """

    /// `officeSmallIntent` with an optional bookshelf against a wall but wider than any wall, so the solver leaves it out
    /// of every layout and says why.
    public static var officeSmallIntentWithAWideShelf: String {
        let shelf =
            #"{"id": "bookshelf-2", "kind": "bookshelf", "zoneID": "work", "minimumWidth": 5.8, "maximumWidth": 5.9, "#
            + #""minimumDepth": 0.3, "maximumDepth": 0.38, "minimumHeight": 1.6, "maximumHeight": 1.9, "#
            + #""required": false, "isAnchor": false, "mount": "floor"},"#
        let againstWall =
            #"{"kind": "againstWall", "item": "bookshelf-2", "items": [], "target": "", "targetKind": "none", "#
            + #""targetOffset": 0, "walls": [], "side": "either", "legs": "all"},"#
        return
            officeSmallIntent
            .replacingOccurrences(of: #"{"id": "ceiling-light-1""#, with: shelf + #" {"id": "ceiling-light-1""#)
            .replacingOccurrences(of: #""relations": ["#, with: #""relations": ["# + againstWall)
    }
}
