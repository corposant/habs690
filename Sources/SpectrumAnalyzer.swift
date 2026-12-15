import Foundation
import Accelerate

// MARK: - Spectrum analysis (FFT of the audio as it plays)

final class SpectrumAnalyzer {
    static let bandCount = 20

    private let fftSize = 2048
    private let log2n: vDSP_Length = 11
    private let fftSetup: FFTSetup
    private var window: [Float]
    private var acc: [Float]
    private var fill = 0
    private var sampleRate: Float = 44100
    private var peakDb: Float = 10

    // Shared between the audio thread and the main thread.
    private let lock = NSLock()
    private var levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private var frames = 0

    /// Audio frames analysed since the last reset, for the diagnostics.
    var framesSeen: Int {
        lock.lock()
        defer { lock.unlock() }
        return frames
    }

    init() {
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: fftSize)
        acc = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
    }

    func process(_ samples: UnsafePointer<Float>, count: Int, sampleRate rate: Float) {
        guard count > 0 else { return }
        if rate > 0 { sampleRate = rate }
        lock.lock()
        frames += count
        lock.unlock()
        for i in 0..<count {
            acc[fill] = samples[i]
            fill += 1
            if fill == fftSize {
                analyze()
                fill = 0
            }
        }
    }

    private func analyze() {
        let half = fftSize / 2
        var windowed = [Float](repeating: 0, count: fftSize)
        vDSP_vmul(acc, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))

        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }

        // Log-spaced bands from 80 Hz up to 8 kHz (or just under Nyquist).
        let bands = SpectrumAnalyzer.bandCount
        let fLo: Float = 80
        let fHi: Float = max(fLo * 2, min(8000, sampleRate * 0.45))
        var dbs = [Float](repeating: -120, count: bands)
        var frameMax: Float = -120
        for b in 0..<bands {
            let f0 = fLo * powf(fHi / fLo, Float(b) / Float(bands))
            let f1 = fLo * powf(fHi / fLo, Float(b + 1) / Float(bands))
            let i0 = min(half - 1, max(1, Int(f0 * Float(fftSize) / sampleRate)))
            let i1 = min(half, max(i0 + 1, Int(f1 * Float(fftSize) / sampleRate)))
            var m: Float = 0
            for k in i0..<i1 { m = max(m, mags[k]) }
            let db = 10 * log10f(m + 1e-9)
            dbs[b] = db
            frameMax = max(frameMax, db)
        }

        // Auto-gain: scale against a slowly decaying peak so the bars use the
        // full height whatever the stream's loudness.
        peakDb = max(10, max(peakDb - 0.02, frameMax))
        let range: Float = 45
        var out = [Float](repeating: 0, count: bands)
        for b in 0..<bands {
            out[b] = min(1, max(0, (dbs[b] - (peakDb - range)) / range))
        }
        lock.lock()
        levels = out
        lock.unlock()
    }

    func snapshot() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return levels
    }

    /// Drops the bars to zero. With `frameCount`, also restarts the count of
    /// frames seen.
    func reset(frameCount: Bool = false) {
        lock.lock()
        levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
        if frameCount { frames = 0 }
        lock.unlock()
    }
}
