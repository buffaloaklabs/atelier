import Foundation
import Testing

@testable import AtelierStudio

/// The pure-Swift FFT's circular autocorrelation (decision 1187).
struct FFT2DTests {
    @Test func autocorrelationOfAnImpulseIsAnImpulse() {
        let width = 16
        let height = 8
        var values = [Double](repeating: 0, count: width * height)
        values[3 * width + 5] = 2
        let result = FFT2D.autocorrelation(values, width: width, height: height)
        #expect(result.count == width * height)
        #expect(abs(result[0] - 4) < 1e-9)
        for index in 1..<result.count {
            #expect(abs(result[index]) < 1e-9)
        }
    }

    @Test func aCosineHasPeaksAtItsPeriod() {
        let width = 64
        let height = 32
        var values = [Double](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                values[y * width + x] = cos(2 * Double.pi * Double(x) / 8)
            }
        }
        let result = FFT2D.autocorrelation(values, width: width, height: height)
        #expect(abs(result[8] - result[0]) < 1e-6)
        #expect(result[8] > result[7] + 1)
        #expect(result[8] > result[9] + 1)
        #expect(result[4] < 0)
    }

    @Test func autocorrelationIsSymmetric() {
        let width = 32
        let height = 16
        var generator: UInt64 = 7
        var values = [Double](repeating: 0, count: width * height)
        for index in values.indices {
            generator = generator &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            values[index] = Double(generator >> 11) / Double(1 << 53)
        }
        let result = FFT2D.autocorrelation(values, width: width, height: height)
        for dy in 0..<height {
            for dx in 0..<width {
                let mirror = ((height - dy) % height) * width + (width - dx) % width
                #expect(abs(result[dy * width + dx] - result[mirror]) < 1e-9)
            }
        }
    }

    @Test func matchesTheDirectSum() {
        let width = 8
        let height = 4
        let values = (0..<(width * height)).map { Double(($0 * 37 + 11) % 17) - 8 }
        let result = FFT2D.autocorrelation(values, width: width, height: height)
        for dy in 0..<height {
            for dx in 0..<width {
                var sum = 0.0
                for y in 0..<height {
                    for x in 0..<width {
                        sum += values[y * width + x] * values[((y + dy) % height) * width + (x + dx) % width]
                    }
                }
                #expect(abs(result[dy * width + dx] - sum) < 1e-9)
            }
        }
    }
}
