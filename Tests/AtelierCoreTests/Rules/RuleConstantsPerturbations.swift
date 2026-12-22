import Foundation

@testable import AtelierCore

/// One change to each `RuleConstants` property, for checking which rules read which property.
///
/// A number grows by 15% (or becomes 0.02 from 0). A range with a positive lower bound and a finite upper bound
/// narrows by a tenth of its span at each end; one with a positive lower bound and no upper bound raises its lower
/// bound by 15%; one from 0 lowers its finite upper bound by 13%. A table of numbers grows each by 15%.
/// `RuleConstantsPerturbations.all` names every property `Mirror` finds, which a test checks.
enum RuleConstantsPerturbations {
    struct Perturbation: Sendable {
        var name: String
        var apply: @Sendable (inout RuleConstants) -> Void
    }

    static func number(_ name: String, _ path: WritableKeyPath<RuleConstants, Double> & Sendable) -> Perturbation {
        Perturbation(name: name) { constants in
            let value = constants[keyPath: path]
            constants[keyPath: path] = value == 0 ? 0.02 : value * 1.15
        }
    }

    static func range(_ name: String, _ path: WritableKeyPath<RuleConstants, ClosedRange<Double>> & Sendable)
        -> Perturbation
    {
        Perturbation(name: name) { constants in
            let range = constants[keyPath: path]
            let lower = range.lowerBound
            let upper = range.upperBound
            if lower > 0 && upper.isFinite {
                let step = (upper - lower) / 10
                constants[keyPath: path] = (lower + step)...(upper - step)
            } else if lower > 0 {
                constants[keyPath: path] = (lower * 1.15)...upper
            } else {
                constants[keyPath: path] = lower...(upper * 0.87)
            }
        }
    }

    static let all: [Perturbation] = [
        number("containmentTolerance", \.containmentTolerance),
        number("sweepEndInsetShare", \.sweepEndInsetShare),
        number("sweepEndInsetMaximum", \.sweepEndInsetMaximum),
        number("contactGrazingAngle", \.contactGrazingAngle),
        number("wallMountTolerance", \.wallMountTolerance),
        number("wallMountAngleTolerance", \.wallMountAngleTolerance),
        number("doorApproachDepth", \.doorApproachDepth),
        number("walkableSillMaximum", \.walkableSillMaximum),
        number("fireplaceClearance", \.fireplaceClearance),
        number("minimumPassageWidth", \.minimumPassageWidth),
        number("gridCellSize", \.gridCellSize),
        number("accessPointOffset", \.accessPointOffset),
        number("accessZoneDepth", \.accessZoneDepth),
        number("sidleWidth", \.sidleWidth),
        number("wideBedWidth", \.wideBedWidth),
        number("twoTierKneeScore", \.twoTierKneeScore),
        range("primaryWalkwayIdeal", \.primaryWalkwayIdeal),
        range("primaryWalkwayAcceptable", \.primaryWalkwayAcceptable),
        range("routeInCorridorIdeal", \.routeInCorridorIdeal),
        range("routeInCorridorAcceptable", \.routeInCorridorAcceptable),
        range("doorwayClearIdeal", \.doorwayClearIdeal),
        range("doorwayClearAcceptable", \.doorwayClearAcceptable),
        range("doorClearDepthIdeal", \.doorClearDepthIdeal),
        range("doorClearDepthAcceptable", \.doorClearDepthAcceptable),
        range("seatWallAheadIdeal", \.seatWallAheadIdeal),
        range("seatWallAheadAcceptable", \.seatWallAheadAcceptable),
        range("seatCenterBehindIdeal", \.seatCenterBehindIdeal),
        range("seatCenterBehindAcceptable", \.seatCenterBehindAcceptable),
        range("groupClosedShareIdeal", \.groupClosedShareIdeal),
        range("groupClosedShareAcceptable", \.groupClosedShareAcceptable),
        range("sofaBackEntryIdeal", \.sofaBackEntryIdeal),
        range("sofaBackEntryAcceptable", \.sofaBackEntryAcceptable),
        range("coffeeTableGapIdeal", \.coffeeTableGapIdeal),
        range("coffeeTableGapAcceptable", \.coffeeTableGapAcceptable),
        range("seatSideTableGapIdeal", \.seatSideTableGapIdeal),
        range("seatSideTableGapAcceptable", \.seatSideTableGapAcceptable),
        number("edgeOverlapRamp", \.edgeOverlapRamp),
        range("conversationDistanceIdeal", \.conversationDistanceIdeal),
        range("conversationDistanceAcceptable", \.conversationDistanceAcceptable),
        number("conversationFacingAngle", \.conversationFacingAngle),
        number("tvWidthPerDiagonal", \.tvWidthPerDiagonal),
        range("tvViewingIdeal", \.tvViewingIdeal),
        range("tvViewingAcceptable", \.tvViewingAcceptable),
        range("seatingFacingAngleIdeal", \.seatingFacingAngleIdeal),
        range("seatingFacingAngleAcceptable", \.seatingFacingAngleAcceptable),
        range("seatingOffsetIdeal", \.seatingOffsetIdeal),
        range("seatingOffsetAcceptable", \.seatingOffsetAcceptable),
        number("seatingOffsetIdealShare", \.seatingOffsetIdealShare),
        number("seatingOffsetAcceptableShare", \.seatingOffsetAcceptableShare),
        range("bedSideIdeal", \.bedSideIdeal),
        range("bedSideAcceptable", \.bedSideAcceptable),
        number("bedSideKnee", \.bedSideKnee),
        range("bedFootIdeal", \.bedFootIdeal),
        range("bedFootAcceptable", \.bedFootAcceptable),
        range("footBenchGapIdeal", \.footBenchGapIdeal),
        range("footBenchGapAcceptable", \.footBenchGapAcceptable),
        range("footBenchOverhangIdeal", \.footBenchOverhangIdeal),
        range("footBenchOverhangAcceptable", \.footBenchOverhangAcceptable),
        range("footBenchAngleIdeal", \.footBenchAngleIdeal),
        range("footBenchAngleAcceptable", \.footBenchAngleAcceptable),
        range("nightstandGapIdeal", \.nightstandGapIdeal),
        range("nightstandGapAcceptable", \.nightstandGapAcceptable),
        number("nightstandHeadShare", \.nightstandHeadShare),
        number("nightstandHeadTolerance", \.nightstandHeadTolerance),
        range("rugUnderSeatIdeal", \.rugUnderSeatIdeal),
        range("rugUnderSeatAcceptable", \.rugUnderSeatAcceptable),
        range("rugPastSofaIdeal", \.rugPastSofaIdeal),
        range("rugPastSofaAcceptable", \.rugPastSofaAcceptable),
        range("rugPastDiningTableIdeal", \.rugPastDiningTableIdeal),
        range("rugPastDiningTableAcceptable", \.rugPastDiningTableAcceptable),
        range("rugPastBedIdeal", \.rugPastBedIdeal),
        range("rugPastBedAcceptable", \.rugPastBedAcceptable),
        range("rugBorderIdeal", \.rugBorderIdeal),
        range("rugBorderAcceptable", \.rugBorderAcceptable),
        range("roomRugBorderIdeal", \.roomRugBorderIdeal),
        range("roomRugBorderAcceptable", \.roomRugBorderAcceptable),
        number("roomRugReach", \.roomRugReach),
        number("roomRugReachRamp", \.roomRugReachRamp),
        range("sofaToWallIdeal", \.sofaToWallIdeal),
        range("sofaToWallAcceptable", \.sofaToWallAcceptable),
        range("coffeeTableToSofaIdeal", \.coffeeTableToSofaIdeal),
        range("coffeeTableToSofaAcceptable", \.coffeeTableToSofaAcceptable),
        range("tvStandToTVIdeal", \.tvStandToTVIdeal),
        range("tvStandToTVAcceptable", \.tvStandToTVAcceptable),
        range("floorCoverageIdeal", \.floorCoverageIdeal),
        range("floorCoverageAcceptable", \.floorCoverageAcceptable),
        range("anchoredBackGapIdeal", \.anchoredBackGapIdeal),
        range("anchoredBackGapAcceptable", \.anchoredBackGapAcceptable),
        range("sofaAgainstWall", \.sofaAgainstWall),
        range("sofaWalkwayBehindIdeal", \.sofaWalkwayBehindIdeal),
        range("sofaWalkwayBehindAcceptable", \.sofaWalkwayBehindAcceptable),
        number("frontUseDepthShelving", \.frontUseDepthShelving),
        number("frontUseDepthShelvingKnee", \.frontUseDepthShelvingKnee),
        number("frontUseDepthDresser", \.frontUseDepthDresser),
        number("frontUseDepthDresserKnee", \.frontUseDepthDresserKnee),
        number("frontUseDepthSmallTable", \.frontUseDepthSmallTable),
        number("frontOpenAcceptableShare", \.frontOpenAcceptableShare),
        range("alignmentIdeal", \.alignmentIdeal),
        range("alignmentAcceptable", \.alignmentAcceptable),
        number("alignmentWallReach", \.alignmentWallReach),
        range("balanceIdeal", \.balanceIdeal),
        range("balanceAcceptable", \.balanceAcceptable),
        range("deadZoneIdeal", \.deadZoneIdeal),
        range("deadZoneAcceptable", \.deadZoneAcceptable),
        number("windowZoneDepth", \.windowZoneDepth),
        number("windowSillAllowance", \.windowSillAllowance),
        number("restingTolerance", \.restingTolerance),
        number("settleReach", \.settleReach),
        range("deskChairClearanceIdeal", \.deskChairClearanceIdeal),
        range("deskChairClearanceAcceptable", \.deskChairClearanceAcceptable),
        number("deskGlareAngle", \.deskGlareAngle),
        range("deskChairDistanceIdeal", \.deskChairDistanceIdeal),
        range("deskChairDistanceAcceptable", \.deskChairDistanceAcceptable),
        range("deskChairAngleIdeal", \.deskChairAngleIdeal),
        range("deskChairAngleAcceptable", \.deskChairAngleAcceptable),
        range("diningClearanceIdeal", \.diningClearanceIdeal),
        range("diningClearanceAcceptable", \.diningClearanceAcceptable),
        range("diningClearanceWalkwayIdeal", \.diningClearanceWalkwayIdeal),
        number("diningWalkwayRamp", \.diningWalkwayRamp),
        number("diningChairReach", \.diningChairReach),
        number("lampReach", \.lampReach),
        range("ceilingLightTableOffsetIdeal", \.ceilingLightTableOffsetIdeal),
        range("ceilingLightTableAcrossAcceptable", \.ceilingLightTableAcrossAcceptable),
        range("ceilingLightTableAlongAcceptable", \.ceilingLightTableAlongAcceptable),
        range("ceilingLightCenterShareIdeal", \.ceilingLightCenterShareIdeal),
        range("ceilingLightCenterShareAcceptable", \.ceilingLightCenterShareAcceptable),
        range("pendantClearanceIdeal", \.pendantClearanceIdeal),
        range("pendantClearanceAcceptable", \.pendantClearanceAcceptable),
        number("floatedWallClearance", \.floatedWallClearance),
        number("tallPieceHeight", \.tallPieceHeight),
        number("seatTableReach", \.seatTableReach),
        number("symmetryReach", \.symmetryReach),
        number("tendencyRatioScale", \.tendencyRatioScale),
        number("tendencyCountScale", \.tendencyCountScale),
        number("tendencyDensityScale", \.tendencyDensityScale),
        number("tendencyDistanceScale", \.tendencyDistanceScale),
        number("profileYawStep", \.profileYawStep),
        number("profileTermWeight", \.profileTermWeight),
        number("profileMissTailShare", \.profileMissTailShare),
        number("profileRugTurn", \.profileRugTurn),
        number("besideDefaultGap", \.besideDefaultGap),
        number("besideFrontShare", \.besideFrontShare),
        number("diningChairGap", \.diningChairGap),
        number("diningChairPitch", \.diningChairPitch),
        number("wallMountCenterHeight", \.wallMountCenterHeight),
        number("wallLampCenterHeight", \.wallLampCenterHeight),
        number("droppedItemPenalty", \.droppedItemPenalty),
        number("ignoredFindingLengthTolerance", \.ignoredFindingLengthTolerance),
        number("ignoredFindingAngleTolerance", \.ignoredFindingAngleTolerance),
        number("ignoredFindingRatioTolerance", \.ignoredFindingRatioTolerance),
        number("ignoredFindingScoreTolerance", \.ignoredFindingScoreTolerance),
        Perturbation(name: "ignoredFindingToleranceOverrides") { constants in
            constants.ignoredFindingToleranceOverrides = constants.ignoredFindingToleranceOverrides.mapValues {
                $0 * 1.15
            }
        },
    ]

    /// Every stored property of `RuleConstants`, by `Mirror`.
    static var propertyNames: [String] {
        Mirror(reflecting: RuleConstants.standard).children.compactMap(\.label)
    }
}
