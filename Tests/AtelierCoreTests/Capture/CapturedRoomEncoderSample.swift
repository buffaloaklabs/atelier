import Foundation

/// What RoomPlan's own `CapturedRoom` encoder wrote, in the iOS 27 simulator on 2026-09-28, after decoding the
/// synthetic RoomPlan capture of the `office-small` fixture (clean, placed with `awkwardPlacement`). Numbers are
/// rounded to five decimals. It is made-up data re-encoded by Apple's encoder, not a device capture.
let capturedRoomEncoderSample = #"""
    {"doors":[{"category":{"door":{"isOpen":false}},"completedEdges":[],"confidence":{"high":{}},"curve":null,
    "dimensions":[0.81,2.03,0],"identifier":"A7BC9578-782F-BFE1-C63E-C31CA1FF4D4C",
    "parentIdentifier":"9422F5EA-C71E-5435-E92D-31A579E4A4CB","polygonCorners":[],"story":0,
    "transform":[-0.83867,0,0.54464,0,0,1,0,0,-0.54464,0,-0.83867,0,42.05055,2.115,-13.33164,1]}],
    "floors":[{"category":{"floor":{}},"completedEdges":[],"confidence":{"high":{}},"curve":null,
    "dimensions":[3.05,3.35,0],"identifier":"BD43DB42-A974-3AA0-E26F-AB06AD6D8A68","parentIdentifier":null,
    "polygonCorners":[[-1.525,1.675,0],[-1.525,-1.675,0],[1.525,-1.675,0],[1.525,1.675,0]],"story":0,
    "transform":[0.83867,0,-0.54464,0,-0.54464,0,-0.83867,0,0,1,0,0,42.19124,1.1,-11.4258,1]}],"objects":[],
    "openings":[],"referenceOriginTransform":[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1],"sections":[],"story":0,
    "version":2,"walls":[{"category":{"wall":{}},"completedEdges":[],"confidence":{"high":{}},"curve":null,
    "dimensions":[3.35,2.44,0],"identifier":"7B1DF5EA-C71B-5435-0233-31A579E7A4CB","parentIdentifier":null,
    "polygonCorners":[],"story":0,"transform":[0.54464,0,0.83867,0,0,1,0,0,-0.83867,0,0.54464,0,40.91227,2.32,
    -10.59523,1]},{"category":{"wall":{}},"completedEdges":[],"confidence":{"high":{}},"curve":null,
    "dimensions":[3.05,2.44,0],"identifier":"2E1FF5EA-C71C-5435-4F31-31A579E6A4CB","parentIdentifier":null,
    "polygonCorners":[],"story":0,"transform":[0.83867,0,-0.54464,0,0,1,0,0,0.54464,0,0.83867,0,43.10351,2.32,
    -10.02103,1]},{"category":{"wall":{}},"completedEdges":[],"confidence":{"high":{}},"curve":null,
    "dimensions":[3.35,2.44,0],"identifier":"E120F5EA-C71D-5435-9C2F-31A579E5A4CB","parentIdentifier":null,
    "polygonCorners":[],"story":0,"transform":[-0.54464,0,-0.83867,0,0,1,0,0,0.83867,0,-0.54464,0,43.47022,2.32,
    -12.25638,1]},{"category":{"wall":{}},"completedEdges":[],"confidence":{"high":{}},"curve":null,
    "dimensions":[3.05,2.44,0],"identifier":"9422F5EA-C71E-5435-E92D-31A579E4A4CB","parentIdentifier":null,
    "polygonCorners":[],"story":0,"transform":[-0.83867,0,0.54464,0,0,1,0,0,-0.54464,0,-0.83867,0,41.27897,2.32,
    -12.83057,1]}],"windows":[{"category":{"window":{}},"completedEdges":[],"confidence":{"high":{}},
    "curve":null,"dimensions":[1.2,1.22,0],"identifier":"33F33763-9A95-2DA8-9AA9-DE936097E19D",
    "parentIdentifier":"2E1FF5EA-C71C-5435-4F31-31A579E6A4CB","polygonCorners":[],"story":0,
    "transform":[0.83867,0,-0.54464,0,0,1,0,0,0.54464,0,0.83867,0,43.08255,2.47,-10.00741,1]}]}
    """#
