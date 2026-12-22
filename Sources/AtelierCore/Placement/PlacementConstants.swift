import Foundation

/// Every tolerance the placement guide grades a real piece against, in meters and degrees (decisions 1291 and 1292).
///
/// Each property says what it measures, its imperial value and where it comes from: "the spec" is the placement
/// guide's design (`2026-12-20-atelier-placement-guide-design.md`, "Tolerances and the color scale", "Wall pieces"
/// and "Ceiling pieces"); "interpretation" marks a value it leaves open, chosen here and listed for the owner's review.
/// Lengths the spec gives in inches are written in inches, so 2″ is exactly 2″ and not 5 cm.
public enum PlacementConstants {
    // MARK: Floor, surface and ceiling pieces

    /// How far a piece may lie from its target and still be placed: 2″ (5.08 cm). Source: the spec; the room's own
    /// alignment counts a wall matched at 5 cm (decision 521), and a tighter placed would claim more than the ghost's
    /// own position is worth.
    public static let placedSlide = 2 * Length.metersPerInch

    /// How far a piece may be turned from its target and still be placed: 2°. Source: the spec, after decision 521;
    /// 2° on a 7-foot sofa moves each end about 1.5″, inside `placedSlide`.
    public static let placedTurnDegrees = 2.0

    /// How far a piece may lie from its target and be near: 6″ (15.24 cm), where the owner stops walking the piece and
    /// starts nudging it. Source: interpretation.
    public static let nearSlide = 6 * Length.metersPerInch

    /// How far a piece may be turned and be near: 10°. Source: interpretation.
    public static let nearTurnDegrees = 10.0

    /// How far a placed piece must slide before it is no longer placed: 3″ (7.62 cm), so a reading at the edge does
    /// not flicker. Source: the spec.
    public static let leaveSlide = 3 * Length.metersPerInch

    /// How far a placed piece must turn before it is no longer placed: 3°. Source: the spec.
    public static let leaveTurnDegrees = 3.0

    // MARK: Wall pieces

    /// How far a wall piece's bottom may sit from its designed height and be placed: 1″ (2.54 cm). Height is measured
    /// from the floor the room was anchored on, which the alignment's slide and turn do not enter, so it is held tighter
    /// than along the wall, and a pair of sconces 2″ apart in height is noticed. Source: the spec.
    public static let placedRise = 1 * Length.metersPerInch

    /// How far a wall piece's height may be off and be near: 4″ (10.16 cm). Source: interpretation.
    public static let nearRise = 4 * Length.metersPerInch

    /// How far a placed wall piece's height must move before it is no longer placed: 1½″ (3.81 cm). Source: the spec.
    public static let leaveRise = 1.5 * Length.metersPerInch

    /// How far from level a wall piece may hang and be placed: 1°; a frame 1° off level drops about ¾″ across 4 feet,
    /// which people see. Source: the spec.
    public static let placedTiltDegrees = 1.0

    /// How far from level a wall piece may hang and be near: 5°. Source: interpretation.
    public static let nearTiltDegrees = 5.0

    /// How far from level a placed wall piece must turn before it is no longer placed: 1.5°. Source: the spec.
    public static let leaveTiltDegrees = 1.5

    /// The farthest a pinch on a wall piece may be from its wall: 1 foot (30.48 cm); a pinch farther off is on
    /// something else and is refused. Source: the spec.
    public static let maximumOffWall = 12 * Length.metersPerInch

    /// The tilt past which two pinches on a wall piece are taken for the wrong corners (`TouchGeometry.orderInDoubt`):
    /// 45°. Nobody hangs a piece so far off level, the corners swapped read about 180°, and the other diagonal reads 50°
    /// to 130° on a piece up to twice as long one way as the other. Source: interpretation (decision 1297).
    public static let orderTiltDegrees = 45.0

    // MARK: Shared

    /// The slide at which, and beyond which, the far color is at its coldest blue: 3 m (about 10 feet). Source:
    /// interpretation.
    public static let coldDistance = 3.0

    /// The turn at which, and beyond which, the far color is at its coldest blue: 90°, a piece facing sideways. Source:
    /// interpretation.
    public static let coldTurnDegrees = 90.0

    /// How far a wall piece's height may be off before the far color is at its coldest blue: 1 m (about 3′ 3″). Source:
    /// interpretation.
    public static let coldRise = 1.0

    /// How far from level a wall piece may hang before the far color is at its coldest blue: 45°. Source:
    /// interpretation.
    public static let coldTiltDegrees = 45.0

    /// The smallest part of a slide that is said or drawn: 1″ (2.54 cm). Source: interpretation.
    public static let wordSlide = 1 * Length.metersPerInch

    /// The smallest turn or tilt that is said or drawn: 1°. Source: interpretation.
    public static let wordDegrees = 1.0

    /// How near a plan wall an item's back edge must lie for its ghost to ride that wall's snap: 0.05 m (about 2″).
    /// Source: the spec, "The ghost".
    public static let wallBackedDistance = 0.05

    /// How far from parallel to a plan wall an item's back edge may be and still ride its snap: 2°. Source:
    /// interpretation.
    public static let wallBackedDegrees = 2.0

    /// How far the distance between two pinched corners may differ from the piece's own before the owner is asked to
    /// check them (`TouchGeometry.needsCheck`); the pose is still read: 2″ (5.08 cm). Source: interpretation.
    public static let cornerMismatch = 2 * Length.metersPerInch

    /// The least distance between two pinches that are read as two points: 0.05 m (about 2″). Source: interpretation.
    public static let minimumPinchSeparation = 0.05

    /// How far a floor or surface piece's width and depth may differ for the panel to offer two pinches across it as a
    /// round piece: 0.01 m (about ⅜″). Source: interpretation (decision 1296).
    public static let roundSizeDifference = 0.01

    /// How precisely a pinch finds a point: 0.02 m (about ¾″). Source: the spec, a first guess until the device check.
    public static let touchPrecision = 0.02

    /// The longest arrow drawn toward a target: 1 m (about 3′ 3″). Source: interpretation.
    public static let arrowMaximumLength = 1.0

    /// Two sizes within this of each other on every side are the same: 0.001 m (1 mm). It finds twins, and keeps a
    /// reading across an edit that leaves the size alone. Source: interpretation.
    public static let sizeTolerance = 0.001
}
