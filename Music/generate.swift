// Writes the ambient loop the saver plays: a deep sub drone under slow, warm
// pads in E minor colours, a little solar wind, a few glassy shimmers, a faint
// pulsar-like ticking far away and, now and then, a planet's low hum.
// Everything is periodic over the loop, so the end runs into the beginning
// without a seam.
//
//   space-music out.wav

import Foundation

let SR = 44100.0
let LOOP = 240.0
let N = Int(SR * LOOP)
let TWO_PI = 2.0 * Double.pi

// change the seed or the chords to get another piece
let seed: UInt64 = 20261206

// E minor colours, eight chords of 30 s, no strong cadences (bass first)
let chords: [[Double]] = [
    [40, 47, 55, 59, 66],  // Em add9
    [36, 43, 50, 52, 67],  // Cadd9
    [35, 42, 49, 59, 66],  // Bsus2
    [33, 40, 48, 55, 59],  // Am9
    [38, 45, 52, 64, 69],  // Dsus2
    [36, 43, 47, 54, 64],  // Cmaj7#11, the lydian colour
    [35, 42, 50, 57, 62],  // Bm7
    [41, 48, 55, 60, 67],  // Fsus2, leads softly back to Em
]
let chordLen = LOOP / Double(chords.count)

struct RNG {
    private var s: UInt64
    init(_ seed: UInt64) {
        s = (seed &+ 0x9E37_79B9_7F4A_7C15) | 1
        for _ in 0..<8 { _ = next() }
    }
    mutating func next() -> UInt64 {
        s ^= s >> 12
        s ^= s << 25
        s ^= s >> 27
        return s &* 2_685_821_657_736_338_717
    }
    mutating func uni() -> Double { Double(next() >> 11) / 9_007_199_254_740_992 }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * uni() }
    mutating func int(_ n: Int) -> Int { Int(next() >> 33) % max(n, 1) }
}

/// A stereo track as long as the loop. Writing past the end wraps around.
final class Bus {
    var l = [Float](repeating: 0, count: N)
    var r = [Float](repeating: 0, count: N)

    @inline(__always) func add(_ i: Int, _ x: Float, _ pan: Float) {
        // equal-power pan, -1 left … 1 right
        let a = (pan + 1) * 0.25 * Float.pi
        let j = i % N
        l[j] += x * cos(a)
        r[j] += x * sin(a)
    }

    func mix(into o: Bus, gain: Float) {
        for i in 0..<N {
            o.l[i] += l[i] * gain
            o.r[i] += r[i] * gain
        }
    }

    func rms() -> Double {
        var s = 0.0
        for i in 0..<N { s += Double(l[i] * l[i] + r[i] * r[i]) }
        return (s / Double(2 * N)).squareRoot()
    }
}

func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

/// Run a per-sample process twice round the loop and keep the second lap:
/// by then every filter and echo holds the tail of the loop's end.
func twice(_ body: (_ i: Int, _ keep: Bool) -> Void) {
    for i in 0..<N { body(i, false) }
    for i in 0..<N { body(i, true) }
}

var rng = RNG(seed)

/// A slow random curve that wraps round the loop: random knots, eased between.
/// Values in -1…1. Used for every slow movement, so nothing repeats on a short cycle.
struct Drift {
    let knots: [Double]
    init(_ count: Int) { knots = (0..<count).map { _ in rng.range(-1, 1) } }
    func at(_ t: Double) -> Double {
        let x = t / LOOP * Double(knots.count)
        let i = Int(x) % knots.count
        let j = (i + 1) % knots.count
        let f = x - floor(x)
        let s = f * f * (3 - 2 * f)
        return knots[i] + (knots[j] - knots[i]) * s
    }
}

// MARK: pads

let pads = Bus()

/// One detuned voice of a pad. It fades in over `fade` seconds, holds for the
/// chord, and fades out while the next chord fades in, so the two sum to a level.
func padVoice(start: Double, midi: Double, gain: Double) {
    let fade = 10.0
    let count = Int((chordLen + fade) * SR)
    let i0 = Int(start * SR)
    let f0 = hz(midi)
    // higher notes are purer
    let bright = max(0.0, min(1.0, (72 - midi) / 40))
    // a soft mix of saw and triangle: partials 1…6
    let harm: [Double] = [1, 0.42 * bright, 0.30 * bright, 0.14 * bright, 0.12 * bright, 0.06 * bright]
    for osc in 0..<3 {
        let cents = (Double(osc) - 1) * 5.5 + rng.range(-1.5, 1.5)
        let f = f0 * pow(2, cents / 1200)
        let pan = Float((Double(osc) - 1) * 0.55 + rng.range(-0.2, 0.2))
        let lfoF = rng.range(0.03, 0.08), lfoP = rng.range(0, TWO_PI)
        let dph = TWO_PI * f / SR
        var ph = rng.range(0, TWO_PI)
        for n in 0..<count {
            let t = Double(n) / SR
            var env: Double
            if t < fade {
                let x = sin(0.5 * Double.pi * t / fade)
                env = x * x
            } else if t < chordLen {
                env = 1
            } else {
                let x = cos(0.5 * Double.pi * (t - chordLen) / fade)
                env = x * x
            }
            env *= 0.8 + 0.2 * sin(TWO_PI * lfoF * t + lfoP)
            var s = 0.0
            for (h, a) in harm.enumerated() where a > 0.001 {
                s += a * sin(ph * Double(h + 1))
            }
            pads.add(i0 + n, Float(s * env * gain / 3), pan)
            ph += dph
            if ph > TWO_PI { ph -= TWO_PI }
        }
    }
}

for (c, notes) in chords.enumerated() {
    let start = Double(c) * chordLen
    for (k, m) in notes.enumerated() {
        // the bass note is the loudest, the top the softest
        let g = k == 0 ? 0.26 : 0.42 - 0.03 * Double(k)
        padVoice(start: start + Double(k) * 0.9, midi: m, gain: g)
        // the bass again an octave up, so it survives small speakers
        if k == 0 { padVoice(start: start + 0.4, midi: m + 12, gain: 0.24) }
    }
}

// the pads pass a soft two-pole low-pass; its cutoff drifts slowly
let padsLP = Bus()
do {
    let d1 = Drift(5), d2 = Drift(7)
    var l1 = 0.0, l2 = 0.0, r1 = 0.0, r2 = 0.0
    twice { i, keep in
        let t = Double(i) / SR
        let cut = 950 + 300 * d1.at(t) + 120 * d2.at(t)
        let k = 1 - exp(-TWO_PI * cut / SR)
        l1 += k * (Double(pads.l[i]) - l1)
        l2 += k * (l1 - l2)
        r1 += k * (Double(pads.r[i]) - r1)
        r2 += k * (r1 - r2)
        if keep {
            padsLP.l[i] = Float(l2)
            padsLP.r[i] = Float(r2)
        }
    }
}

// MARK: drone

let drone = Bus()
do {
    // whole numbers of cycles in the loop, so the drone meets itself at the seam
    let root = (hz(28) * LOOP).rounded() / LOOP   // E1
    let rootB = root + 2 / LOOP                    // detuned copy: one beat every 120 s
    let fifth = (hz(35) * LOOP).rounded() / LOOP   // B1
    let swell = Drift(9)
    for i in 0..<N {
        let t = Double(i) / SR
        let amp = 0.8 + 0.2 * swell.at(t)
        let a = sin(TWO_PI * root * t) * 0.5
        let b = sin(TWO_PI * rootB * t + 1.3) * 0.35
        let c = sin(TWO_PI * fifth * t + 0.7) * 0.15
        let x = Float((a + b + c) * amp)
        drone.l[i] = x
        drone.r[i] = x
    }
}

// MARK: solar wind

let wind = Bus()
do {
    var nl = [Float](repeating: 0, count: N), nr = [Float](repeating: 0, count: N)
    for i in 0..<N {
        nl[i] = Float(rng.range(-1, 1))
        nr[i] = Float(rng.range(-1, 1))
    }
    // a high-pass at about 140 Hz, then two low-pass poles whose cutoff wanders
    let gust = Drift(6), shape = Drift(8), shapeR = Drift(8)
    var bl = 0.0, br = 0.0
    var l1 = 0.0, l2 = 0.0, r1 = 0.0, r2 = 0.0
    let kHigh = 1 - exp(-TWO_PI * 140 / SR)
    twice { i, keep in
        let t = Double(i) / SR
        bl += kHigh * (Double(nl[i]) - bl)
        br += kHigh * (Double(nr[i]) - br)
        let k = 1 - exp(-TWO_PI * (620 + 260 * shape.at(t)) / SR)
        let kR = 1 - exp(-TWO_PI * (620 + 260 * shapeR.at(t)) / SR)
        l1 += k * (Double(nl[i]) - bl - l1)
        l2 += k * (l1 - l2)
        r1 += kR * (Double(nr[i]) - br - r1)
        r2 += kR * (r1 - r2)
        if keep {
            let g = 0.55 + 0.45 * gust.at(t)
            wind.l[i] = Float(l2 * g)
            wind.r[i] = Float(r2 * g)
        }
    }
}

// MARK: shimmer

let shimmer = Bus()

/// A glassy tone with a long decay: sine with soft partials, fading in and out.
func glint(at start: Double, midi: Double, vel: Double, pan: Double) {
    let f = hz(midi)
    let dur = 14.0
    let count = Int(dur * SR)
    let i0 = Int(start * SR)
    let parts: [(ratio: Double, amp: Double, tau: Double)] = [
        (1.0, 1.0, 5.0), (1.004, 0.5, 4.2), (2.0, 0.22, 2.2), (3.0, 0.06, 1.0),
    ]
    let phases = parts.map { _ in rng.range(0, TWO_PI) }
    for n in 0..<count {
        let t = Double(n) / SR
        // soft onset, and the last 4 s fade to nothing
        let attack = t < 0.05 ? 0.5 - 0.5 * cos(Double.pi * t / 0.05) : 1
        let x = max(0, min(1, (dur - t) / 4))
        let tail = x * x * (3 - 2 * x)
        var s = 0.0
        for (k, p) in parts.enumerated() {
            s += p.amp * exp(-t / p.tau) * sin(TWO_PI * f * p.ratio * t + phases[k])
        }
        shimmer.add(i0 + n, Float(s * attack * tail * vel * 0.5), Float(pan))
    }
}

do {
    var t = rng.range(4, 12)
    while t < LOOP - 4 {
        let chord = chords[Int(t / chordLen) % chords.count]
        // a chord tone, lifted into the octave above
        var m = chord[1 + rng.int(chord.count - 1)] + 12
        while m < 64 { m += 12 }
        glint(at: t, midi: min(m, 84), vel: rng.range(0.25, 0.5), pan: rng.range(-0.8, 0.8))
        t += rng.range(10, 25)
    }
}

// an echo that crosses from side to side
let shimmerEcho = Bus()
do {
    let d = Int(0.63 * SR)
    var bufL = [Float](repeating: 0, count: d), bufR = [Float](repeating: 0, count: d)
    var w = 0
    var lpL: Float = 0, lpR: Float = 0
    twice { i, keep in
        let inL = shimmer.l[i], inR = shimmer.r[i]
        let outL = bufL[w], outR = bufR[w]
        lpL += 0.25 * (outL - lpL)
        lpR += 0.25 * (outR - lpR)
        bufL[w] = inR * 0.6 + lpR * 0.46
        bufR[w] = inL * 0.6 + lpL * 0.46
        w = (w + 1) % d
        if keep {
            shimmerEcho.l[i] = inL + outL
            shimmerEcho.r[i] = inR + outR
        }
    }
}

// MARK: pulsar

let pulsar = Bus()

/// One soft blip of a faint, far-off transmitter.
func blip(at start: Double, pitch: Double, len: Double, pan: Double, amp: Double) {
    let count = Int(len * 4 * SR)
    let i0 = Int(start * SR)
    for n in 0..<count {
        let t = Double(n) / SR
        let attack = min(1, t / 0.003)
        let s = sin(TWO_PI * pitch * t) * exp(-t / len) * attack * amp
        pulsar.add(i0 + n, Float(s), Float(pan))
    }
}

do {
    // two short runs per loop: a steady pulse, with dashes now and then
    var t = rng.range(12, 30)
    for _ in 0..<2 {
        let p = rng.range(0.85, 1.25)
        let pitch = rng.range(1150, 1400)
        let pan = rng.range(-0.9, 0.9)
        var at = t
        for n in 0..<(10 + rng.int(6)) {
            let dash = rng.uni() < 0.2
            blip(at: at, pitch: pitch, len: dash ? 0.16 : 0.04, pan: pan, amp: rng.range(0.6, 1))
            // a little pause after every group of four
            at += p * (n % 4 == 3 ? 1.8 : 1)
        }
        t += rng.range(110, 130)
    }
}

// MARK: planet hum

let hum = Bus()

/// A low swell that rises and falls over `dur` seconds, with a fifth and an octave.
func swellHum(at start: Double, dur: Double, midi: Double, gain: Double) {
    let count = Int(dur * SR)
    let i0 = Int(start * SR)
    let f = hz(midi)
    for n in 0..<count {
        let t = Double(n) / SR
        let u = t / dur
        let e = sin(Double.pi * u)
        let s = sin(TWO_PI * f * t) + 0.5 * sin(TWO_PI * 1.5 * f * t + 0.4) + 0.25 * sin(TWO_PI * 2 * f * t + 1.1)
        hum.add(i0 + n, Float(s * e * e * gain), 0)
    }
}

swellHum(at: 60, dur: 50, midi: 33, gain: 0.12)    // A1
swellHum(at: 170, dur: 45, midi: 31, gain: 0.10)   // G1

// MARK: the space around it

/// A large, dark room: eight delay lines feeding each other.
func reverb(_ send: Bus) -> Bus {
    let out = Bus()
    let lens = [2473, 2767, 3217, 3557, 3907, 4127, 4421, 4801]
    let rt60 = 8.5
    let gains = lens.map { Float(pow(10, -3 * Double($0) / (rt60 * SR))) }
    var lines = lens.map { [Float](repeating: 0, count: $0) }
    var idx = [Int](repeating: 0, count: 8)
    var damp = [Float](repeating: 0, count: 8)
    let dampK: Float = 0.32

    // short all-pass filters smear the attacks before they reach the lines
    let apLens = [347, 113, 241, 167]
    var ap = apLens.map { [Float](repeating: 0, count: $0) }
    var apIdx = [Int](repeating: 0, count: 4)
    @inline(__always) func allpass(_ k: Int, _ x: Float) -> Float {
        let d = ap[k][apIdx[k]]
        let y = d - 0.6 * x
        ap[k][apIdx[k]] = x + 0.6 * y
        apIdx[k] = (apIdx[k] + 1) % apLens[k]
        return y
    }

    let pre = Int(0.045 * SR)
    var preL = [Float](repeating: 0, count: pre), preR = [Float](repeating: 0, count: pre)
    var pw = 0
    var v = [Float](repeating: 0, count: 8)

    twice { i, keep in
        let dl = preL[pw], dr = preR[pw]
        preL[pw] = send.l[i]
        preR[pw] = send.r[i]
        pw = (pw + 1) % pre
        let inL = allpass(1, allpass(0, dl))
        let inR = allpass(3, allpass(2, dr))

        var sum: Float = 0
        for k in 0..<8 {
            let x = lines[k][idx[k]]
            damp[k] += dampK * (x - damp[k])
            v[k] = damp[k]
            sum += v[k]
        }
        let h = sum * 0.25  // Householder: each line hears all the others
        var oL: Float = 0, oR: Float = 0
        for k in 0..<8 {
            let fb = (v[k] - h) * gains[k]
            lines[k][idx[k]] = fb + (k & 1 == 0 ? inL : inR)
            idx[k] = (idx[k] + 1) % lens[k]
            if k & 1 == 0 { oL += v[k] } else { oR += v[k] }
        }
        if keep {
            out.l[i] = oL * 0.3
            out.r[i] = oR * 0.3
        }
    }
    return out
}

func report(_ name: String, _ b: Bus) {
    FileHandle.standardError.write(String(format: "  %-8@ %6.1f dB\n", name as NSString, 20 * log10(max(b.rms(), 1e-9))).data(using: .utf8)!)
}
FileHandle.standardError.write("levels (RMS):\n".data(using: .utf8)!)
report("pads", padsLP)
report("drone", drone)
report("wind", wind)
report("shimmer", shimmerEcho)
report("pulsar", pulsar)
report("hum", hum)

let send = Bus()
padsLP.mix(into: send, gain: 0.36)
shimmerEcho.mix(into: send, gain: 0.55)
pulsar.mix(into: send, gain: 0.8)
hum.mix(into: send, gain: 0.15)
let wet = reverb(send)
report("reverb", wet)

let master = Bus()
padsLP.mix(into: master, gain: 1.0)
drone.mix(into: master, gain: 0.12)
wind.mix(into: master, gain: 0.25)
shimmerEcho.mix(into: master, gain: 0.34)
pulsar.mix(into: master, gain: 0.05)
hum.mix(into: master, gain: 0.7)
wet.mix(into: master, gain: 0.7)

// nothing above what a speaker should make, nothing below what it can play
do {
    var l1 = 0.0, l2 = 0.0, r1 = 0.0, r2 = 0.0
    var hl = 0.0, hr = 0.0
    let k = 1 - exp(-TWO_PI * 3800 / SR)
    let kh = 1 - exp(-TWO_PI * 28 / SR)
    let src = Bus()
    master.mix(into: src, gain: 1)
    twice { i, keep in
        l1 += k * (Double(src.l[i]) - l1)
        l2 += k * (l1 - l2)
        r1 += k * (Double(src.r[i]) - r1)
        r2 += k * (r1 - r2)
        hl += kh * (l2 - hl)
        hr += kh * (r2 - hr)
        if keep {
            master.l[i] = Float(l2 - hl)
            master.r[i] = Float(r2 - hr)
        }
    }
}

// level: a gentle mix, rounding off anything that sticks out
var peak: Float = 0
for i in 0..<N { peak = max(peak, max(abs(master.l[i]), abs(master.r[i]))) }
let rmsBefore = master.rms()
// aim for about -21.5 dB RMS (about -20 LUFS), but never past the peak limit
let wantGain = Float(pow(10, -21.5 / 20) / max(rmsBefore, 1e-9))
let g = wantGain
@inline(__always) func soft(_ x: Float) -> Float {
    // linear up to 0.5, then bending towards 0.708 (-3 dBFS)
    let a = abs(x)
    if a <= 0.5 { return x }
    let y = 0.5 + 0.208 * tanh((a - 0.5) / 0.208)
    return x < 0 ? -y : y
}
var clipped = 0
for i in 0..<N {
    let a = master.l[i] * g, b = master.r[i] * g
    if abs(a) > 0.5 || abs(b) > 0.5 { clipped += 1 }
    master.l[i] = soft(a)
    master.r[i] = soft(b)
}
report("master", master)
FileHandle.standardError.write(String(format: "  peak before %.1f dB, gain %.1f dB, %d samples in the soft knee (%.3f %%)\n",
    20 * log10(Double(peak)), 20 * log10(Double(g)), clipped, 100 * Double(clipped) / Double(N)).data(using: .utf8)!)

// how well the end meets the beginning, against an ordinary step inside
var inner: Float = 0
for i in stride(from: 1000, to: N - 1, by: 997) { inner = max(inner, abs(master.l[i + 1] - master.l[i])) }
let seam = abs(master.l[0] - master.l[N - 1])
FileHandle.standardError.write(String(format: "  seam step %.5f, largest ordinary step %.5f\n", seam, inner).data(using: .utf8)!)

// MARK: wav

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "ambient.wav"
var data = Data(capacity: 44 + N * 4)
func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
data.append(contentsOf: Array("RIFF".utf8))
put32(UInt32(36 + N * 4))
data.append(contentsOf: Array("WAVEfmt ".utf8))
put32(16)
put16(1)
put16(2)
put32(UInt32(SR))
put32(UInt32(SR) * 4)
put16(4)
put16(16)
data.append(contentsOf: Array("data".utf8))
put32(UInt32(N * 4))
var pcm = [Int16](repeating: 0, count: N * 2)
for i in 0..<N {
    // triangular dither
    let dl = Float(rng.uni() - rng.uni()), dr = Float(rng.uni() - rng.uni())
    pcm[2 * i] = Int16(max(-32768, min(32767, (master.l[i] * 32767 + dl).rounded())))
    pcm[2 * i + 1] = Int16(max(-32768, min(32767, (master.r[i] * 32767 + dr).rounded())))
}
pcm.withUnsafeBytes { data.append(contentsOf: $0) }
try! data.write(to: URL(fileURLWithPath: path))
FileHandle.standardError.write("wrote \(path) (\(Int(LOOP)) s)\n".data(using: .utf8)!)
