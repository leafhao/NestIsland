import Accelerate
import Foundation

/// Owned by the process tap's serial queue. The callback only copies mono PCM.
/// Analyze the newest overlapping window once per display tick, even if input
/// arrives in many small packets. No PCM leaves this object.
final class SpectrumAnalyzer: @unchecked Sendable {
    static let bandCount = 40
    static let size = 4096
    private let fft: vDSP.FFT<DSPSplitComplex>
    private let window: [Float]
    private let edges: [Int]
    private var ring = [Float](repeating: 0, count: size)
    private var cursor = 0
    private var fresh = false
    private var frame = [Float](repeating: 0, count: size)
    private var real = [Float](repeating: 0, count: size/2)
    private var imag = [Float](repeating: 0, count: size/2)
    private var outReal = [Float](repeating: 0, count: size/2)
    private var outImag = [Float](repeating: 0, count: size/2)
    private var power = [Float](repeating: 0, count: size/2)
    private var levels = [CGFloat](repeating: 0, count: bandCount)
    private var reference: Float = -24

    init?(sampleRate: Double) {
        guard sampleRate.isFinite, (8000...384000).contains(sampleRate),
              let fft = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self) else { return nil }
        self.fft = fft
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                             count: Self.size, isHalfWindow: false)
        // Logarithmic bands. Reserve at least one bin per bar at low frequencies.
        let hz = sampleRate / Double(Self.size)
        let upper = min(16000, sampleRate / 2)
        var bins = [max(1, Int((40 / hz).rounded()))]
        for i in 1...Self.bandCount {
            let frequency = 40 * pow(upper / 40, Double(i) / Double(Self.bandCount))
            bins.append(max(bins[i-1]+1, Int((frequency / hz).rounded())))
        }
        edges = bins
    }

    func append(_ input: UnsafeBufferPointer<Float>) {
        guard let base = input.baseAddress, !input.isEmpty else { return }
        let n = min(Self.size, input.count)
        let src = base.advanced(by: input.count - n)
        let first = min(n, Self.size - cursor)
        ring.withUnsafeMutableBufferPointer { dst in
            dst.baseAddress!.advanced(by: cursor).update(from: src, count: first)
            if n > first { dst.baseAddress!.update(from: src.advanced(by:first), count: n-first) }
        }
        cursor = (cursor + n) % Self.size
        fresh = true
    }

    func read() -> [CGFloat] {
        let n = Self.size
        if fresh {
            fresh = false
            for i in 0..<n {
                frame[i] = ring[(cursor+i) & (n-1)] * window[i]
            }
            real.withUnsafeMutableBufferPointer { r in
                imag.withUnsafeMutableBufferPointer { i in
                    outReal.withUnsafeMutableBufferPointer { a in
                        outImag.withUnsafeMutableBufferPointer { b in
                            var input = DSPSplitComplex(realp:r.baseAddress!, imagp:i.baseAddress!)
                            var output = DSPSplitComplex(realp:a.baseAddress!, imagp:b.baseAddress!)
                            frame.withUnsafeBytes {
                                vDSP_ctoz($0.bindMemory(to:DSPComplex.self).baseAddress!, 2, &input, 1, vDSP_Length(n/2))
                            }
                            fft.forward(input: input, output: &output)
                            vDSP_zvmags(&output, 1, &power, 1, vDSP_Length(n/2))
                        }
                    }
                }
            }
        } else {
            // A stalled tap must not freeze the last frame.
            vDSP_vclr(&power, 1, vDSP_Length(n/2))
        }
        let scale = Float(4) / Float(n*n)
        var db = [Float](repeating: -120, count: Self.bandCount)
        for i in db.indices {
            let peak = power[edges[i]..<edges[i+1]].max() ?? 0
            guard peak.isFinite, peak > 0 else { continue }
            // Modest treble compensation keeps cymbals visible alongside bass.
            db[i] = 10 * log10f(peak * scale) + 9 * Float(i)/Float(Self.bandCount-1)
        }
        reference = max(-54, reference - 0.32, db.max()! + 2)
        for i in levels.indices {
            let target = CGFloat(min(1, max(0, 1 + (db[i]-reference)/43)))
            levels[i] += (target-levels[i]) * (target > levels[i] ? 0.80 : 0.19)
            if levels[i] < 0.005 { levels[i] = 0 }
        }
        return levels
    }

    static func bars(_ bands: [CGFloat], count: Int) -> [CGFloat] {
        guard count > 0, bands.count >= count else { return [] }
        if bands.count == count { return bands }
        return (0..<count).map { i in
            let lo = i * bands.count / count
            let hi = (i+1) * bands.count / count
            return bands[lo..<hi].max() ?? 0
        }
    }
}
