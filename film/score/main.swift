import Foundation

// Usage Bloom — original orchestral score, synthesized from scratch (no samples, no stock music).
// Strings (poly-BLEP supersaw ensembles through TPT state-variable filters), pizzicato and harp
// (Karplus–Strong), celesta (FM bells), brass, timpani, cymbals, riser, and a Freeverb hall.
// Every cue is placed on the film's timeline in seconds.   usage: score out.wav

let sr = 48000.0
let touch = CommandLine.arguments.contains("--touch")
let length = 34.0
let N = Int(length * sr)
var dryL = [Float](repeating: 0, count: N), dryR = [Float](repeating: 0, count: N)
var sendL = [Float](repeating: 0, count: N), sendR = [Float](repeating: 0, count: N)

struct Rng { var s: UInt64; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double((s >> 11) & 0xFFFFFFFFFFFFF) / Double(1 << 52) } }
var rng = Rng(s: 0xB100_5EED)
func noise() -> Double { rng.next() * 2 - 1 }
func mtof(_ m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }

/// Mix a mono buffer into the stereo bus with constant-power pan and a reverb send.
func mix(_ buf: [Float], at start: Double, gain: Double, pan: Double = 0, rev: Double = 0.3) {
    let s0 = Int(start * sr)
    let a = (pan + 1) * .pi / 4
    let gl = Float(cos(a) * gain), gr = Float(sin(a) * gain)
    let rl = Float(cos(a) * gain * rev), rr = Float(sin(a) * gain * rev)
    for i in 0..<buf.count {
        let j = s0 + i
        if j < 0 { continue }
        if j >= N { break }
        let v = buf[i]
        dryL[j] += v * gl; dryR[j] += v * gr
        sendL[j] += v * rl; sendR[j] += v * rr
    }
}

struct SVF {
    var ic1 = 0.0, ic2 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0
    mutating func set(_ fc: Double, q: Double = 0.7071) {
        let g = tan(.pi * min(fc, sr * 0.45) / sr), k = 1 / q
        a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2
    }
    mutating func low(_ v0: Double) -> Double {
        let v3 = v0 - ic2, v1 = a1 * ic1 + a2 * v3, v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        return v2
    }
    mutating func high(_ v0: Double) -> Double {
        let v3 = v0 - ic2, v1 = a1 * ic1 + a2 * v3, v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        return v0 - 1.4142 * v1 - v2
    }
}

func blep(_ t: Double, _ dt: Double) -> Double {
    if t < dt { let x = t / dt; return x + x - x * x - 1 }
    if t > 1 - dt { let x = (t - 1) / dt; return x * x + x + x + 1 }
    return 0
}

/// Smooth attack / sustain / exponential release envelope.
func env(_ t: Double, attack: Double, dur: Double, release: Double) -> Double {
    if t < 0 { return 0 }
    let a = t < attack ? 0.5 - 0.5 * cos(.pi * t / attack) : 1
    if t <= dur { return a }
    return a * exp(-(t - dur) / max(release / 4.6, 0.001))
}

// MARK: - instruments

/// Bowed string section: 5 detuned saws, delayed vibrato, warm low-pass.
func strings(_ m: Double, _ start: Double, _ dur: Double, vel: Double, attack: Double = 0.8, release: Double = 1.6,
             bright: Double = 0.6, pan: Double = 0, rev: Double = 0.45, tremolo: Double = 0) {
    let f = mtof(m)
    let total = dur + release
    let n = Int(total * sr)
    var out = [Float](repeating: 0, count: n)
    let detune = [-12.0, -5.5, 0, 6.0, 11.5]
    var phases = detune.map { _ in rng.next() }
    let vibRate = 4.6 + rng.next() * 1.2, vibPhase = rng.next() * 6.28
    var lp = SVF(), lp2 = SVF()
    let cutoffBase = min(9000, 700 + f * (2.2 + 3.2 * bright))
    for i in 0..<n {
        let t = Double(i) / sr
        if i % 32 == 0 {
            let open = 0.55 + 0.45 * min(1, t / max(attack, 0.05))
            lp.set(cutoffBase * open, q: 0.62); lp2.set(cutoffBase * open * 1.4, q: 0.6)
        }
        let vib = 1 + 0.0032 * min(1, max(0, (t - 0.35) / 0.6)) * sin(2 * .pi * vibRate * t + vibPhase)
        var s = 0.0
        for k in 0..<detune.count {
            let dt = f * pow(2, detune[k] / 1200) * vib / sr
            phases[k] += dt
            if phases[k] >= 1 { phases[k] -= 1 }
            s += 2 * phases[k] - 1 - blep(phases[k], dt)
        }
        s = lp2.low(lp.low(s / 5))
        let trem = tremolo > 0 ? 1 - tremolo * (0.5 + 0.5 * sin(2 * .pi * 7.5 * t)) : 1
        out[i] = Float(s * env(t, attack: attack, dur: dur, release: release) * trem)
    }
    mix(out, at: start, gain: vel, pan: pan, rev: rev)
}

func chord(_ notes: [Double], _ start: Double, _ dur: Double, vel: Double, attack: Double = 0.9, release: Double = 1.8,
           bright: Double = 0.55, rev: Double = 0.5, tremolo: Double = 0) {
    for (i, m) in notes.enumerated() {
        let pan = notes.count > 1 ? (Double(i) / Double(notes.count - 1) - 0.5) * 0.9 : 0
        let low = m < 45
        strings(m, start, dur, vel: vel * (low ? 1.15 : 1) * (m > 76 ? 0.7 : 1), attack: attack, release: release,
                bright: low ? bright * 0.5 : bright, pan: low ? 0 : pan, rev: rev, tremolo: tremolo)
    }
}

/// Karplus–Strong plucked string (pizzicato / harp) with fractional-delay tuning.
func pluck(_ m: Double, _ start: Double, vel: Double, decay: Double = 0.985, bright: Double = 0.5, len: Double = 1.6, pan: Double = 0, rev: Double = 0.35) {
    let f = mtof(m)
    let n = Int(len * sr)
    let d = sr / f
    let size = Int(d) + 3
    var line = [Double](repeating: 0, count: size)
    var lp = SVF(); lp.set(800 + 6000 * bright)
    for i in 0..<size { line[i] = lp.low(noise()) }
    var out = [Float](repeating: 0, count: n)
    var w = 0, prev = 0.0
    var body = SVF(); body.set(min(12000, f * 6 + 1500))
    for i in 0..<n {
        let rp = Double(w) - d
        let rpos = rp < 0 ? rp + Double(size) : rp
        let i0 = Int(rpos) % size, i1 = (i0 + 1) % size, fr = rpos - floor(rpos)
        let y = line[i0] * (1 - fr) + line[i1] * fr
        let v = decay * (0.5 * y + 0.5 * prev)
        prev = y
        line[w] = v
        w = (w + 1) % size
        let a = min(1, Double(i) / (sr * 0.002))
        out[i] = Float(body.low(y) * a)
    }
    mix(out, at: start, gain: vel, pan: pan, rev: rev)
}

/// Celesta / glockenspiel-like FM bell.
func bell(_ m: Double, _ start: Double, vel: Double, len: Double = 2.2, pan: Double = 0, rev: Double = 0.55) {
    let f = mtof(m)
    let n = Int(len * sr)
    var out = [Float](repeating: 0, count: n)
    for i in 0..<n {
        let t = Double(i) / sr
        let idx = 1.6 * exp(-t * 7) + 0.25
        let mod = sin(2 * .pi * f * 3.5 * t) * idx
        let body = sin(2 * .pi * f * t + mod) * exp(-t * 2.1)
        let strike = sin(2 * .pi * f * 2 * t) * exp(-t * 9) * 0.35 + sin(2 * .pi * f * 4.07 * t) * exp(-t * 16) * 0.12
        let a = min(1, t / 0.0015)
        out[i] = Float((body + strike) * a)
    }
    mix(out, at: start, gain: vel, pan: pan, rev: rev)
}

/// Brass section chord tone: saws with a fast-opening filter.
func brass(_ m: Double, _ start: Double, _ dur: Double, vel: Double, release: Double = 0.9, pan: Double = 0, rev: Double = 0.45) {
    let f = mtof(m)
    let n = Int((dur + release) * sr)
    var out = [Float](repeating: 0, count: n)
    var ph = [rng.next(), rng.next(), rng.next()]
    let det = [-4.0, 0, 4.5]
    var lp = SVF()
    for i in 0..<n {
        let t = Double(i) / sr
        if i % 32 == 0 {
            let fe = 1.4 + 6.5 * (1 - exp(-t / 0.07)) * (0.55 + 0.45 * exp(-t / 0.5))
            lp.set(min(7000, f * fe), q: 0.9)
        }
        var s = 0.0
        for k in 0..<3 {
            let dt = f * pow(2, det[k] / 1200) * (1 + 0.002 * sin(2 * .pi * 5.2 * t)) / sr
            ph[k] += dt; if ph[k] >= 1 { ph[k] -= 1 }
            s += 2 * ph[k] - 1 - blep(ph[k], dt)
        }
        out[i] = Float(lp.low(s / 3) * env(t, attack: 0.045, dur: dur, release: release))
    }
    mix(out, at: start, gain: vel, pan: pan, rev: rev)
}

func timpani(_ m: Double, _ start: Double, vel: Double, len: Double = 2.6, rev: Double = 0.4) {
    let f = mtof(m)
    let n = Int(len * sr)
    var out = [Float](repeating: 0, count: n)
    let partials: [(Double, Double, Double)] = [(1, 1, 1.6), (1.504, 0.5, 1.1), (1.742, 0.3, 0.8), (2.0, 0.25, 0.6), (2.245, 0.12, 0.45)]
    var lp = SVF(); lp.set(900)
    var phs = partials.map { _ in 0.0 }
    for i in 0..<n {
        let t = Double(i) / sr
        let bend = 1 + 0.035 * exp(-t / 0.05)
        var s = 0.0
        for (k, p) in partials.enumerated() {
            phs[k] += f * p.0 * bend / sr
            s += sin(2 * .pi * phs[k]) * p.1 * exp(-t / p.2)
        }
        s += lp.low(noise()) * exp(-t / 0.025) * 1.2
        out[i] = Float(s * min(1, t / 0.002) * 0.6)
    }
    mix(out, at: start, gain: vel, rev: rev)
}

func roll(_ m: Double, _ start: Double, _ end: Double, from: Double, to: Double) {
    var t = start
    var k = 0
    while t < end {
        let f = (t - start) / (end - start)
        timpani(m, t, vel: (from + (to - from) * f) * (0.85 + 0.15 * rng.next()), len: 0.8)
        t += 0.085 - 0.03 * f
        k += 1
    }
}

func cymbal(_ start: Double, vel: Double, len: Double = 4.5) {
    let n = Int(len * sr)
    for ch in 0..<2 {
        var out = [Float](repeating: 0, count: n)
        var hp = SVF(); hp.set(3200)
        var hp2 = SVF(); hp2.set(6500)
        for i in 0..<n {
            let t = Double(i) / sr
            let e = exp(-t / 1.25) * 0.8 + exp(-t / 0.08) * 0.6
            out[i] = Float((hp.high(noise()) * 0.6 + hp2.high(noise()) * 0.5) * e * min(1, t / 0.003))
        }
        mix(out, at: start, gain: vel, pan: ch == 0 ? -0.7 : 0.7, rev: 0.5)
    }
}

/// Reverse-cymbal style riser that stops dead on `end`.
func riser(_ start: Double, _ end: Double, vel: Double) {
    let n = Int((end - start) * sr)
    for ch in 0..<2 {
        var out = [Float](repeating: 0, count: n)
        var bp = SVF()
        for i in 0..<n {
            let f = Double(i) / Double(n)
            if i % 32 == 0 { bp.set(600 + 9000 * f * f, q: 1.2) }
            out[i] = Float(bp.low(noise()) * pow(f, 2.6))
        }
        mix(out, at: start, gain: vel, pan: ch == 0 ? -0.5 : 0.5, rev: 0.6)
    }
}

func boom(_ start: Double, vel: Double) {
    let n = Int(2.2 * sr)
    var out = [Float](repeating: 0, count: n)
    var ph = 0.0
    for i in 0..<n {
        let t = Double(i) / sr
        ph += (36 + 22 * exp(-t / 0.12)) / sr
        out[i] = Float(sin(2 * .pi * ph) * exp(-t / 0.7) * min(1, t / 0.004))
    }
    mix(out, at: start, gain: vel, rev: 0.1)
}

// MARK: - Felt piano, bass and percussion

/// Small inharmonicity and a pair of beating unisons give each struck note its own decay.
func felt(_ key: Double, _ start: Double, _ gain: Double, pan: Double = 0, length: Double = 2.5) {
    let f = mtof(key), n = Int(length * sr)
    var out = [Float](repeating: 0, count: n)
    var attack = SVF()
    attack.set(2200)
    for i in 0..<n {
        let t = Double(i) / sr, p = 2 * Double.pi * t * f
        let fundamental = (0.52 * sin(p) + 0.42 * sin(p * 1.0014)) * exp(-2.05 * t)
        let harmonics = 0.31 * sin(2.0007 * p) * exp(-3.6 * t) + 0.16 * sin(3.003 * p) * exp(-4.9 * t)
        let hammer = 0.07 * sin(5.015 * p) * exp(-11 * t) + 0.17 * attack.low(noise()) * exp(-72 * t)
        let envelope = min(1, t / 0.003) * min(1, (length - t) / 0.04)
        out[i] = Float((fundamental + harmonics + hammer) * envelope)
    }
    mix(out, at: start, gain: gain, pan: pan, rev: 0.37)
}

func bass(_ note: Double, _ at: Double, _ length: Double, _ gain: Double) {
    let n = Int(length * sr), f = mtof(note)
    var buf = [Float](repeating: 0, count: n)
    for i in 0..<n {
        let t = Double(i) / sr, p = 2 * Double.pi * f * t
        let a = min(1, t / 0.019) * min(1, (length - t) / 0.085) * exp(-0.8 * t)
        buf[i] = Float((sin(p) + 0.41 * sin(2 * p) + 0.18 * sin(3 * p)) * a)
    }
    mix(buf, at: at, gain: gain, rev: 0.06)
}

/// A bass drum, a brushed frame drum, and a short stereo shaker.
func drum(_ kind: Int, _ at: Double, _ gain: Double, _ pan: Double = 0) {
    let length = [0.55, 0.29, 0.13][kind], n = Int(length * sr)
    var buf = [Float](repeating: 0, count: n)
    var hp = SVF(), lp = SVF()
    hp.set(kind == 1 ? 1250 : 6800)
    lp.set(kind == 1 ? 5100 : 10500)
    for i in 0..<n {
        let t = Double(i) / sr
        let brush = lp.low(hp.high(noise()))
        let y: Double
        switch kind {
        case 0:
            let phase = 2 * Double.pi * (55 * t + 2.3 * (1 - exp(-t * 54)))
            y = (sin(phase) + 0.21 * sin(phase * 1.97)) * exp(-10 * t) + 0.05 * brush * exp(-120 * t)
        case 1: y = 0.58 * sin(2 * .pi * 187 * t) * exp(-30 * t) + 1.5 * brush * exp(-19 * t)
        default: y = brush * exp(-34 * t)
        }
        buf[i] = Float(y * min(1, t / 0.0018) * min(1, (length - t) / 0.01))
    }
    mix(buf, at: at, gain: gain, pan: pan, rev: kind == 0 ? 0.06 : 0.32)
}

// MARK: - Two arrangements in D, 120 BPM. Every two seconds is one bar.

let d = [38.0, 45, 54, 57, 62, 64, 69]
let b = [35.0, 42, 50, 54, 59, 62, 69]
let g = [31.0, 43, 50, 55, 59, 62, 69]
let a = [33.0, 45, 52, 57, 61, 64, 71]
let em = [40.0, 47, 52, 55, 59, 62, 66]
let sus = [33.0, 45, 52, 57, 62, 64, 69]
let minor = [31.0, 43, 50, 55, 58, 62, 69]
let ost = touch ? [0, 2, 3, 4, 3, 2, 1, 2] : [0, 1, 3, 1, 4, 3, 2, 1]

// Interrupted thought. A typing rhythm resolves into two warning knocks, then a breath.
for (i, key) in [62.0, 69, 76, 78, 81].enumerated() {
    felt(key, 0.03 + Double(i) * 0.245, 0.10 - Double(i) * 0.009, pan: Double(i - 2) * 0.16)
    drum(2, 0.045 + Double(i) * 0.245, 0.07)
}
chord(b, 0, 1.4, vel: 0.042, attack: 0.52, release: 0.65)
for (i, t) in [1.5, 1.82].enumerated() {
    drum(0, t, 0.32)
    felt(i == 0 ? 64 : 58, t, 0.115, length: 0.85)
    brass(46, t, 0.17, vel: 0.075, release: 0.24)
}
chord(minor, 1.55, 1.27, vel: 0.053, attack: 0.21, release: 0.55)
chord(sus, 2.8, 0.78, vel: 0.063, attack: 0.18, release: 0.22, bright: 0.8)
riser(2.6, 3.81, vel: 0.09)
roll(38, 3.15, 3.74, from: 0.025, to: 0.185)

let changes = touch ? [d, g, b, a, g, em, d, b, minor, d, g, b, sus] : [d, b, g, a, b, g, d, em, g, a, b, g, sus]
let motif = touch ? [74.0, 76, 78, 81, 83, 81, 78, 76] : [81.0, 78, 76, 74, 69, 74, 76, 78]
for (i, notes) in changes.enumerated() {
    let t = 4 + Double(i) * 2
    let quiet = i == 4 || i == 5 || (touch && i == 8)
    let swell = i == 0 || i == 9 || i == 12
    let intensity = quiet ? 0.52 : (swell ? 1.16 : 0.91)
    let root = notes[0]
    chord(notes, t, 1.92, vel: 0.076 * intensity, attack: swell ? 0.085 : 0.35,
          release: quiet ? 0.68 : 1.12, bright: quiet ? 0.32 : 0.61, rev: 0.52)
    bass(root, t, 1.33, 0.14 * intensity)
    if !quiet { bass(root + 7, t + 1.49, 0.48, 0.072) }
    if swell || i == 2 {
        timpani(root, t, vel: 0.19)
        cymbal(t, vel: 0.064, len: 2.65)
        for (j, m) in notes[2...4].enumerated() { brass(m, t, 1.18, vel: 0.046, pan: Double(j - 1) * 0.42) }
    }
    for j in 0..<8 {
        let beat = t + 0.25 * Double(j) + (j % 2 == 1 ? 0.009 : 0)
        let pan = sin(Double(j) * 1.35) * 0.55
        let note = notes[ost[j] + 1] + 12
        if !quiet || j % 2 == 0 {
            felt(note, beat, (j % 4 == 0 ? 0.060 : 0.036) * intensity, pan: pan, length: 1.33)
            if touch { pluck(note, beat, vel: 0.089, bright: 0.26, len: 0.8, pan: -pan) }
        }
        if !quiet && i > 0 {
            strings(note - 12, beat, 0.108, vel: 0.078, attack: 0.016, release: 0.115, bright: 0.64, pan: -pan)
            if j == 0 || j == 4 || (i >= 7 && j == 3) { drum(0, beat, j == 3 ? 0.072 : 0.19) }
            if j == 2 || j == 6 { drum(1, beat, touch ? 0.065 : 0.095, j == 2 ? -0.21 : 0.21) }
            drum(2, beat, j % 2 == 0 ? 0.039 : 0.08, pan)
        }
    }
    let m = notes[4] + 12
    strings(m, t, 1.78, vel: 0.050 * intensity, attack: 0.44, release: 0.83, bright: 0.42, pan: -0.32, rev: 0.63)
    if i != 8 || !touch {
        let lead = motif[i % motif.count]
        let high = notes.map { $0 + 12 }.min(by: { abs($0 - lead) < abs($1 - lead) })!
        felt(high, t, quiet ? 0.075 : 0.096, pan: 0.18)
        strings(high - 12, t + 0.015, 1.36, vel: 0.069 * intensity, attack: 0.115, release: 0.65, bright: 0.58, pan: 0.25)
        bell(notes[5] + 12, t + 1.51, vel: 0.025, len: 1.56, pan: -0.28)
    }
}

// Accents land on the petals, the style selections and the final bloom.
for start in [4.0, 7, 22, 30] {
    for (i, m) in [62.0, 66, 69, 74, 76, 81, 86].enumerated() {
        let when = start + Double(i) * (start == 7 ? 0.124 : 0.064)
        bell(m, when, vel: 0.033, len: 1.7, pan: Double(i - 3) * 0.22)
    }
}
for t in (touch ? [12.0, 15, 18, 20, 22, 24] : [12.0, 15, 18, 19.2, 20.4, 21.6, 22.8, 24]) {
    drum(1, t, 0.064)
    felt(81, t, 0.047, length: 0.5)
}
riser(16.7, 17.98, vel: 0.047)
riser(28.4, 29.91, vel: 0.09)
roll(33, 29.17, 29.91, from: 0.037, to: 0.174)
for t in [4.0, 30] { boom(t, vel: 0.21) }
timpani(38, 30, vel: 0.32)
cymbal(30, vel: 0.112)
chord(d + [74, 78], 30, 2.3, vel: 0.087, attack: 0.063, release: 1.68, bright: 0.75, rev: 0.65)
for (i, m) in [50.0, 57, 62, 66, 69].enumerated() {
    brass(m, 30, 1.48, vel: 0.068, release: 1.4, pan: Double(i - 2) * 0.26)
}
felt(74, 31.5, 0.127, length: 2.48)
bell(86, 31.52, vel: 0.043, len: 2.4)

// MARK: - hall reverb (Freeverb) + master

func freeverb(_ inp: [Float], spread: Int) -> [Float] {
    let scale = sr / 44100
    let combT = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617].map { Int(Double($0 + spread) * scale) }
    let apT = [556, 441, 341, 225].map { Int(Double($0 + spread) * scale) }
    let feedback: Float = 0.72 * 0.28 + 0.7, damp: Float = 0.48 * 0.4
    var combs = combT.map { [Float](repeating: 0, count: $0) }
    var cIdx = [Int](repeating: 0, count: 8), store = [Float](repeating: 0, count: 8)
    var aps = apT.map { [Float](repeating: 0, count: $0) }
    var aIdx = [Int](repeating: 0, count: 4)
    let pre = Int(0.028 * sr)
    var out = [Float](repeating: 0, count: inp.count)
    for i in 0..<inp.count {
        let x = (i >= pre ? inp[i - pre] : 0) * 0.015
        var s: Float = 0
        for c in 0..<8 {
            let y = combs[c][cIdx[c]]
            store[c] = y * (1 - damp) + store[c] * damp
            combs[c][cIdx[c]] = x + store[c] * feedback
            cIdx[c] = (cIdx[c] + 1) % combT[c]
            s += y
        }
        for a in 0..<4 {
            let b = aps[a][aIdx[a]]
            aps[a][aIdx[a]] = s + b * 0.5
            s = b - s
            aIdx[a] = (aIdx[a] + 1) % apT[a]
        }
        out[i] = s
    }
    return out
}

let wetL = freeverb(sendL, spread: 0), wetR = freeverb(sendR, spread: 23)
var outL = [Float](repeating: 0, count: N), outR = [Float](repeating: 0, count: N)
var peak: Float = 0
for i in 0..<N {
    let l = dryL[i] + wetL[i] * 2.4, r = dryR[i] + wetR[i] * 2.4
    outL[i] = tanhf(l * 1.6) / 1.6; outR[i] = tanhf(r * 1.6) / 1.6
    peak = max(peak, abs(outL[i]), abs(outR[i]))
}
let norm = 0.78 / max(peak, 1e-6)
let fadeStart = Int(32.6 * sr)
var pcm = Data(capacity: N * 4)
for i in 0..<N {
    var g = norm
    if i < Int(0.03 * sr) { g *= Float(i) / Float(0.03 * sr) }
    if i > fadeStart { g *= Float(max(0, 1 - Double(i - fadeStart) / (1.4 * sr))) }
    for v in [outL[i] * g, outR[i] * g] {
        var s = Int16(max(-32767, min(32767, v * 32767))).littleEndian
        withUnsafeBytes(of: &s) { pcm.append(contentsOf: $0) }
    }
}
var wav = Data()
func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { wav.append(contentsOf: $0) } }
func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { wav.append(contentsOf: $0) } }
wav.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm.count)); wav.append("WAVEfmt ".data(using: .ascii)!)
u32(16); u16(1); u16(2); u32(UInt32(sr)); u32(UInt32(sr) * 4); u16(4); u16(16)
wav.append("data".data(using: .ascii)!); u32(UInt32(pcm.count)); wav.append(pcm)
try! wav.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print(String(format: "peak before norm %.3f, gain %.2f", peak, norm))
