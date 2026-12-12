import Foundation
import Testing

@testable import AtelierCore

/// `SurfaceFinish`: what a floor or wall is finished in, and `LabColor.linearSRGB`, which the export draws it with
/// (decision 760).
struct SurfaceFinishTests {
    @Test func linearSRGBOfWhiteIsOne() {
        let white = LabColor(l: 100, a: 0, b: 0).linearSRGB
        #expect(abs(white.red - 1) < 1e-4)
        #expect(abs(white.green - 1) < 1e-4)
        #expect(abs(white.blue - 1) < 1e-4)
    }

    @Test func linearSRGBIsClampedOutsideTheGamut() {
        for color in [LabColor(l: 100, a: 80, b: 0), LabColor(l: 0, a: 0, b: -120)] {
            let linear = color.linearSRGB
            for channel in [linear.red, linear.green, linear.blue] {
                #expect(channel.isFinite)
                #expect((0...1).contains(channel))
            }
        }
    }

    @Test func srgbIsTheGammaOfLinear() {
        func gamma(_ value: Double) -> Double {
            value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
        }
        for color in [LabColor(l: 52.3, a: -1.5, b: 20), LabColor(l: 30, a: 9, b: 18), LabColor(l: 90, a: 40, b: -60)] {
            let linear = color.linearSRGB
            let encoded = color.srgb
            #expect(abs(encoded.red - gamma(linear.red)) < 1e-9)
            #expect(abs(encoded.green - gamma(linear.green)) < 1e-9)
            #expect(abs(encoded.blue - gamma(linear.blue)) < 1e-9)
        }
    }

    static let everySource: [FinishSource] = [.lab, .hex, .photo, .imported(from: .magicPlan, value: "Hardwood")]

    @Test func finishRoundTripsWithEverySource() throws {
        for source in Self.everySource {
            let finish = SurfaceFinish(
                kind: .wood, color: LabColor(l: 62, a: 8, b: 28), lrv: 41.5, name: "White oak", source: source)
            let data = try ContractCoding.encoder.encode(finish)
            #expect(try ContractCoding.decoder.decode(SurfaceFinish.self, from: data) == finish)
            let text = String(decoding: data, as: UTF8.self)
            if case .imported = source {
                #expect(text.contains(#""from" : "magicPlan""#))
                #expect(text.contains(#""type" : "imported""#))
                #expect(text.contains(#""value" : "Hardwood""#))
            }
        }
    }

    @Test func aFinishWithoutColorOmitsTheKey() throws {
        let finish = SurfaceFinish(kind: .carpet, source: .lab)
        let object = try #require(
            try JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(finish)) as? [String: Any])
        #expect(object["color"] == nil)
        #expect(object["lrv"] == nil)
        #expect(object["name"] == nil)
        #expect(Set(object.keys) == ["kind", "source"])
        #expect(finish.shownColor == SurfaceKind.carpet.defaultColor)
    }

    @Test func finishValidation() {
        func issues(_ finish: SurfaceFinish) -> [ValidationIssue] {
            var list = IssueList()
            finish.check(at: "", into: &list)
            return list.items
        }
        #expect(
            issues(SurfaceFinish(kind: .paint, color: LabColor(l: 101, a: 0, b: 0), source: .lab)).map(\.path) == [
                "/color/l"
            ])
        for lrv in [-1, 101, Double.nan] {
            #expect(issues(SurfaceFinish(kind: .paint, lrv: lrv, source: .lab)).map(\.path) == ["/lrv"])
        }
        #expect(issues(SurfaceFinish(kind: .paint, name: "  ", source: .lab)).map(\.path) == ["/name"])
        #expect(
            issues(SurfaceFinish(kind: .paint, name: String(repeating: "x", count: 101), source: .lab)).map(\.path)
                == ["/name"])
        #expect(issues(SurfaceFinish(kind: .paint, name: String(repeating: "x", count: 100), source: .lab)).isEmpty)
        #expect(
            issues(SurfaceFinish(kind: .wood, source: .imported(from: .magicPlan, value: ""))).map(\.path)
                == ["/source/value"])
        #expect(issues(SurfaceFinish(kind: .paint, color: LabColor(l: 50, a: 0, b: 0), lrv: 0, source: .lab)).isEmpty)
    }

    @Test(arguments: SurfaceKind.allCases)
    func everyKindHasAValidDefaultColor(kind: SurfaceKind) {
        var list = IssueList()
        kind.defaultColor.check(at: "", into: &list)
        #expect(list.isEmpty)
    }

    @Test func finishMatchesItsSchema() throws {
        for source in Self.everySource {
            let finish = SurfaceFinish(
                kind: .tile, color: LabColor(l: 82, a: 0, b: 2), lrv: 70, name: "Gray", source: source)
            let issues = JSONSchemaValidator.validate(
                try ContractCoding.encoder.encode(finish), against: SurfaceFinish.jsonSchema,
                definitions: ContractSchemas.definitions)
            #expect(issues.isEmpty, "\(issues)")
        }
    }
}
