import Foundation

/// A radix-2 two-dimensional FFT in pure Swift, for a swatch's autocorrelation (decision 1187). `AtelierStudio` imports
/// Foundation only, so Accelerate is not available here; the buffers are split real and imaginary `[Double]`s, the
/// twiddles are computed once per length, and the loops run over unsafe buffer pointers so a debug build stays quick.
enum FFT2D {
    /// The circular autocorrelation of `values`, a `width × height` row-major grid whose sides are powers of two, at
    /// least 2: element `dy × width + dx` is the sum over every pixel of `v(x, y) × v((x + dx) mod width,
    /// (y + dy) mod height)`. A caller wanting the linear autocorrelation pads with zeros first.
    ///
    /// The grid is real, so its spectrum is kept for columns 0 … width / 2 alone, two real rows or columns share each
    /// complex transform, and rows wholly zero (a caller's padding) are skipped.
    static func autocorrelation(_ values: [Double], width: Int, height: Int) -> [Double] {
        precondition(isPowerOfTwo(width) && isPowerOfTwo(height), "FFT2D's sides must be powers of two")
        precondition(width >= 2 && height >= 2, "FFT2D's sides must be at least 2")
        precondition(values.count == width * height, "values must hold width × height elements")
        let half = width / 2 + 1
        let rows = Plan(length: width)
        let columns = Plan(length: height)
        var spectrumRe = [Double](repeating: 0, count: height * half)
        var spectrumIm = [Double](repeating: 0, count: height * half)
        var rowRe = [Double](repeating: 0, count: width)
        var rowIm = [Double](repeating: 0, count: width)
        var columnRe = [Double](repeating: 0, count: height)
        var columnIm = [Double](repeating: 0, count: height)
        var result = [Double](repeating: 0, count: width * height)
        values.withUnsafeBufferPointer { input in
            spectrumRe.withUnsafeMutableBufferPointer { sRe in
                spectrumIm.withUnsafeMutableBufferPointer { sIm in
                    rowRe.withUnsafeMutableBufferPointer { rRe in
                        rowIm.withUnsafeMutableBufferPointer { rIm in
                            columnRe.withUnsafeMutableBufferPointer { cRe in
                                columnIm.withUnsafeMutableBufferPointer { cIm in
                                    result.withUnsafeMutableBufferPointer { output in
                                        let buffers = Buffers(
                                            input: input.baseAddress!, spectrumRe: sRe.baseAddress!,
                                            spectrumIm: sIm.baseAddress!, rowRe: rRe.baseAddress!,
                                            rowIm: rIm.baseAddress!, columnRe: cRe.baseAddress!,
                                            columnIm: cIm.baseAddress!, output: output.baseAddress!)
                                        run(buffers, width: width, height: height, rows: rows, columns: columns)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return result
    }

    private struct Buffers {
        let input: UnsafePointer<Double>
        let spectrumRe: UnsafeMutablePointer<Double>
        let spectrumIm: UnsafeMutablePointer<Double>
        let rowRe: UnsafeMutablePointer<Double>
        let rowIm: UnsafeMutablePointer<Double>
        let columnRe: UnsafeMutablePointer<Double>
        let columnIm: UnsafeMutablePointer<Double>
        let output: UnsafeMutablePointer<Double>
    }

    private static func run(_ b: Buffers, width: Int, height: Int, rows: Plan, columns: Plan) {
        let half = width / 2 + 1
        // The forward transform's rows, two real rows to a complex transform, kept for columns 0 … width / 2.
        var row = 0
        while row < height {
            let first = b.input + row * width
            let second = b.input + (row + 1) * width
            var empty = true
            for x in 0..<width where first[x] != 0 || second[x] != 0 {
                empty = false
                break
            }
            if !empty {
                for x in 0..<width {
                    b.rowRe[x] = first[x]
                    b.rowIm[x] = second[x]
                }
                transform1D(b.rowRe, b.rowIm, plan: rows)
                separate(
                    b.rowRe, b.rowIm, length: width, count: half, firstRe: b.spectrumRe + row * half,
                    firstIm: b.spectrumIm + row * half, secondRe: b.spectrumRe + (row + 1) * half,
                    secondIm: b.spectrumIm + (row + 1) * half, stride: 1)
            }
            row += 2
        }
        // The forward transform's columns, then the power spectrum, which is real.
        for column in 0..<half {
            for y in 0..<height {
                b.columnRe[y] = b.spectrumRe[y * half + column]
                b.columnIm[y] = b.spectrumIm[y * half + column]
            }
            transform1D(b.columnRe, b.columnIm, plan: columns)
            for y in 0..<height {
                let re = b.columnRe[y]
                let im = b.columnIm[y]
                b.spectrumRe[y * half + column] = re * re + im * im
            }
        }
        // The second transform's columns: two real columns of the power spectrum to a complex transform.
        var column = 0
        while column < half {
            let paired = column + 1 < half
            for y in 0..<height {
                b.columnRe[y] = b.spectrumRe[y * half + column]
                b.columnIm[y] = paired ? b.spectrumRe[y * half + column + 1] : 0
            }
            transform1D(b.columnRe, b.columnIm, plan: columns)
            if paired {
                separate(
                    b.columnRe, b.columnIm, length: height, count: height, firstRe: b.spectrumRe + column,
                    firstIm: b.spectrumIm + column, secondRe: b.spectrumRe + column + 1,
                    secondIm: b.spectrumIm + column + 1, stride: half)
            } else {
                for y in 0..<height {
                    b.spectrumRe[y * half + column] = b.columnRe[y]
                    b.spectrumIm[y * half + column] = b.columnIm[y]
                }
            }
            column += 2
        }
        // The second transform's rows. Each full row is Hermitian, columns past width / 2 the conjugates of those
        // kept, so its transform is real, and two rows share a complex transform.
        let scale = 1 / Double(width * height)
        row = 0
        while row < height {
            let firstRe = b.spectrumRe + row * half
            let firstIm = b.spectrumIm + row * half
            let secondRe = b.spectrumRe + (row + 1) * half
            let secondIm = b.spectrumIm + (row + 1) * half
            for x in 0..<width {
                // z = first + i × second, each taken from its kept half or as the conjugate of its mirror.
                let kept = x < half
                let index = kept ? x : width - x
                let sign = kept ? 1.0 : -1.0
                let aRe = firstRe[index]
                let aIm = sign * firstIm[index]
                let cRe = secondRe[index]
                let cIm = sign * secondIm[index]
                b.rowRe[x] = aRe - cIm
                b.rowIm[x] = aIm + cRe
            }
            transform1D(b.rowRe, b.rowIm, plan: rows)
            for x in 0..<width {
                b.output[row * width + x] = b.rowRe[x] * scale
                b.output[(row + 1) * width + x] = b.rowIm[x] * scale
            }
            row += 2
        }
    }

    /// Splits the transform `z` of `a + i × b`, for real `a` and `b`, into the transforms of `a` and `b`:
    /// A[k] = (z[k] + conj z[−k]) / 2 and B[k] = (z[k] − conj z[−k]) / 2i, for k below `count`, stored `stride` apart.
    private static func separate(
        _ re: UnsafeMutablePointer<Double>, _ im: UnsafeMutablePointer<Double>, length: Int, count: Int,
        firstRe: UnsafeMutablePointer<Double>, firstIm: UnsafeMutablePointer<Double>,
        secondRe: UnsafeMutablePointer<Double>, secondIm: UnsafeMutablePointer<Double>, stride: Int
    ) {
        for k in 0..<count {
            let mirror = (length - k) & (length - 1)
            let zRe = re[k]
            let zIm = im[k]
            let mRe = re[mirror]
            let mIm = -im[mirror]
            firstRe[k * stride] = (zRe + mRe) / 2
            firstIm[k * stride] = (zIm + mIm) / 2
            secondRe[k * stride] = (zIm - mIm) / 2
            secondIm[k * stride] = (mRe - zRe) / 2
        }
    }

    static func isPowerOfTwo(_ value: Int) -> Bool {
        value > 0 && value & (value - 1) == 0
    }

    /// The smallest power of two at least `value`.
    static func powerOfTwo(atLeast value: Int) -> Int {
        var result = 1
        while result < value {
            result <<= 1
        }
        return result
    }

    /// One length's twiddles and bit-reversal table.
    struct Plan {
        let length: Int
        let cosines: [Double]
        let sines: [Double]
        let reversed: [Int]

        init(length: Int) {
            self.length = length
            let half = max(length / 2, 1)
            cosines = (0..<half).map { cos(-2 * Double.pi * Double($0) / Double(length)) }
            sines = (0..<half).map { sin(-2 * Double.pi * Double($0) / Double(length)) }
            var bits = 0
            while (1 << bits) < length {
                bits += 1
            }
            reversed = (0..<length).map { index in
                var result = 0
                var rest = index
                for _ in 0..<bits {
                    result = (result << 1) | (rest & 1)
                    rest >>= 1
                }
                return result
            }
        }
    }

    /// An iterative radix-2 decimation-in-time transform of `plan.length` elements, in place.
    private static func transform1D(_ re: UnsafeMutablePointer<Double>, _ im: UnsafeMutablePointer<Double>, plan: Plan)
    {
        let length = plan.length
        guard length > 1 else { return }
        plan.reversed.withUnsafeBufferPointer { reversed in
            for index in 0..<length {
                let other = reversed[index]
                if other > index {
                    let swapRe = re[index]
                    re[index] = re[other]
                    re[other] = swapRe
                    let swapIm = im[index]
                    im[index] = im[other]
                    im[other] = swapIm
                }
            }
        }
        plan.cosines.withUnsafeBufferPointer { cosines in
            plan.sines.withUnsafeBufferPointer { sines in
                var size = 2
                while size <= length {
                    let half = size / 2
                    let step = length / size
                    var start = 0
                    while start < length {
                        var twiddle = 0
                        for offset in 0..<half {
                            let even = start + offset
                            let odd = even + half
                            let wRe = cosines[twiddle]
                            let wIm = sines[twiddle]
                            let oddRe = re[odd]
                            let oddIm = im[odd]
                            let evenRe = re[even]
                            let evenIm = im[even]
                            let tRe = oddRe * wRe - oddIm * wIm
                            let tIm = oddRe * wIm + oddIm * wRe
                            re[odd] = evenRe - tRe
                            im[odd] = evenIm - tIm
                            re[even] = evenRe + tRe
                            im[even] = evenIm + tIm
                            twiddle += step
                        }
                        start += size
                    }
                    size <<= 1
                }
            }
        }
    }
}
