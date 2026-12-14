import Foundation

extension LabColor {
    /// The CIEDE2000 perceptual color difference (ΔE₀₀) between this color and `other` under standard parametric
    /// weighting factors (k_L = k_C = k_H = 1; Sharma, Wu, and Dalal 2005).
    public func deltaE2000(_ other: LabColor) -> Double {
        let twentyFiveToSeventh = 6_103_515_625.0  // 25⁷
        let degreesPerRadian = 180.0 / Double.pi
        let radiansPerDegree = Double.pi / 180.0

        let c1 = hypot(a, b)
        let c2 = hypot(other.a, other.b)
        let cBar = (c1 + c2) * 0.5
        let cBar7 = pow(cBar, 7)
        let g = 0.5 * (1.0 - (cBar7 / (cBar7 + twentyFiveToSeventh)).squareRoot())

        let a1Prime = (1.0 + g) * a
        let a2Prime = (1.0 + g) * other.a
        let c1Prime = hypot(a1Prime, b)
        let c2Prime = hypot(a2Prime, other.b)

        func huePrime(aPrime: Double, b: Double) -> Double {
            if aPrime == 0 && b == 0 { return 0 }
            let angle = atan2(b, aPrime) * degreesPerRadian
            return angle >= 0 ? angle : angle + 360.0
        }

        let h1Prime = huePrime(aPrime: a1Prime, b: b)
        let h2Prime = huePrime(aPrime: a2Prime, b: other.b)

        let deltaLPrime = other.l - l
        let deltaCPrime = c2Prime - c1Prime

        let cProduct = c1Prime * c2Prime
        let deltahPrime: Double
        if cProduct == 0 {
            deltahPrime = 0
        } else {
            let diff = h2Prime - h1Prime
            if abs(diff) <= 180.0 {
                deltahPrime = diff
            } else if diff > 180.0 {
                deltahPrime = diff - 360.0
            } else {
                deltahPrime = diff + 360.0
            }
        }
        let deltaHPrime = 2.0 * cProduct.squareRoot() * sin((deltahPrime * 0.5) * radiansPerDegree)

        let lBarPrime = (l + other.l) * 0.5
        let cBarPrime = (c1Prime + c2Prime) * 0.5

        let hBarPrime: Double
        if cProduct == 0 {
            hBarPrime = h1Prime + h2Prime
        } else if abs(h1Prime - h2Prime) <= 180.0 {
            hBarPrime = (h1Prime + h2Prime) * 0.5
        } else if h1Prime + h2Prime < 360.0 {
            hBarPrime = (h1Prime + h2Prime + 360.0) * 0.5
        } else {
            hBarPrime = (h1Prime + h2Prime - 360.0) * 0.5
        }

        let t1 = 0.17 * cos((hBarPrime - 30.0) * radiansPerDegree)
        let t2 = 0.24 * cos((2.0 * hBarPrime) * radiansPerDegree)
        let t3 = 0.32 * cos((3.0 * hBarPrime + 6.0) * radiansPerDegree)
        let t4 = 0.20 * cos((4.0 * hBarPrime - 63.0) * radiansPerDegree)
        let t = 1.0 - t1 + t2 + t3 - t4

        let deltaTheta = 30.0 * exp(-pow((hBarPrime - 275.0) / 25.0, 2))
        let cBarPrime7 = pow(cBarPrime, 7)
        let rc = 2.0 * (cBarPrime7 / (cBarPrime7 + twentyFiveToSeventh)).squareRoot()

        let lMinus50Squared = (lBarPrime - 50.0) * (lBarPrime - 50.0)
        let sl = 1.0 + (0.015 * lMinus50Squared) / (20.0 + lMinus50Squared).squareRoot()
        let sc = 1.0 + 0.045 * cBarPrime
        let sh = 1.0 + 0.015 * cBarPrime * t
        let rt = -sin((2.0 * deltaTheta) * radiansPerDegree) * rc

        let termL = deltaLPrime / sl
        let termC = deltaCPrime / sc
        let termH = deltaHPrime / sh

        let sum = termL * termL + termC * termC + termH * termH + rt * termC * termH
        return max(0.0, sum).squareRoot()
    }
}
