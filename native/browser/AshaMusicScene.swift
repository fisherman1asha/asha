import Accelerate
import AppKit
import CoreAudio
import MetalKit
import os
import SceneKit

// The worlds behind the words of a song: a rainy neon street, the sea under the moon,
// the last drive of the summer and a torchlit hall. The sea is drawn by a
// shader, the rest is built of triangles. Their lights follow the low end of the song.
enum AshaWorld: Int, CaseIterable {
    case neon = 1, sea = 3, drive, hall, basement
    var title: String {
        switch self {
        case .neon: return ashaText("Neon Rain")
        case .sea: return ashaText("Moonlit Sea")
        case .drive: return ashaText("Last Summer")
        case .hall: return ashaText("Great Hall")
        case .basement: return ashaText("The Basement")
        }
    }
    // Its list in the worlds folder; the sea has none.
    var place: String? { [.neon: "street", .drive: "drive", .hall: "hall", .basement: "basement"][self] }
    func step(_ by: Int) -> AshaWorld {
        let all = AshaWorld.allCases, at = all.firstIndex(of: self) ?? 0
        return all[((at + by) % all.count + all.count) % all.count]
    }
    private static let key = "asha-music-world"
    static var saved: AshaWorld {
        get { AshaWorld(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .neon }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

final class AshaWorldView: MTKView {
    // Three rows of four, the same on both sides, so nothing depends on how a compiler pads.
    private struct Uniforms { var move = SIMD4<Float>(repeating: 0); var size = SIMD4<Float>(repeating: 1); var accent = SIMD4<Float>(1, 0.5, 0.35, 1) }

    var onTrouble: ((String) -> Void)?
    private(set) var world = AshaWorld.saved
    private let queue: MTLCommandQueue?
    private var pipelines: [Int: MTLRenderPipelineState] = [:]
    private var building: Set<Int> = []
    private var uniforms = Uniforms()
    private var before = 0.0, came = 0.0, travel: Float = 40, speed: Float = 0, loudest: Float = 0.05
    private(set) var beat: Float = 0
    private var busy = false
    // How much of the full size is drawn. It only ever steps down, and seldom: a picture whose
    // size keeps changing shimmers. A card too slow even then draws every other frame, evenly.
    private static let shares: [CGFloat] = [0.55, 0.46, 0.38, 0.32]
    private var rung = 0, late = 0, slow = false, odd = false, settled = 0.0
    private static let compiler = DispatchQueue(label: "asha.worlds", qos: .userInitiated)

    init() {
        let gpu = MTLCreateSystemDefaultDevice()
        queue = gpu?.makeCommandQueue()
        super.init(frame: .zero, device: gpu)
        colorPixelFormat = .bgra8Unorm
        framebufferOnly = true
        autoResizeDrawable = false
        isPaused = true
        enableSetNeedsDisplay = false
        clearColor = MTLClearColorMake(0, 0, 0, 1)
        layer?.isOpaque = true
        layer?.magnificationFilter = .linear
        setAccessibilityElement(false)
    }
    required init(coder: NSCoder) { fatalError() }

    // The words above take the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ next: AshaWorld) {
        world = next
        AshaWorld.saved = next
        came = CACurrentMediaTime()
        // Every place costs its own; each starts sharp and finds its size while it fades in.
        rung = 0; late = 0; slow = false; settled = came + 0.2
        prepare(next)
    }

    func setAccent(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return }
        uniforms.accent = SIMD4<Float>(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), 1)
    }

    private func prepare(_ world: AshaWorld) {
        guard world == .sea, pipelines[world.rawValue] == nil, !building.contains(world.rawValue) else { return }
        guard let device else { onTrouble?("no Metal device"); return }
        building.insert(world.rawValue)
        let format = colorPixelFormat, id = world.rawValue
        Self.compiler.async { [weak self] in
            var made: MTLRenderPipelineState?, trouble = ""
            do {
                let library = try device.makeLibrary(source: "#define WORLD \(id)\n" + Self.shader, options: nil)
                let plan = MTLRenderPipelineDescriptor()
                plan.vertexFunction = library.makeFunction(name: "world_vertex")
                plan.fragmentFunction = library.makeFunction(name: "world_fragment")
                plan.colorAttachments[0].pixelFormat = format
                made = try device.makeRenderPipelineState(descriptor: plan)
            } catch { trouble = error.localizedDescription }
            DispatchQueue.main.async {
                guard let self else { return }
                self.building.remove(id)
                self.pipelines[id] = made
                self.came = CACurrentMediaTime()
                if made == nil { NSLog("Asha: world %d: %@", id, trouble); self.onTrouble?(trouble) }
            }
        }
    }

    private func judge(_ took: Double) {
        let time = CACurrentMediaTime()
        guard time > settled else { return }
        let room = slow ? 0.018 : 0.0095
        late = took > room ? late + 1 : max(0, late - 1)
        guard late > 12 else { return }
        late = 0
        settled = time + 1
        if rung < Self.shares.count - 1 { rung += 1 } else if !slow { slow = true; rung = 1 }
    }

    // One picture. The view of the words calls this with every frame of its own.
    func step(bass: Float, hears: Bool, playing: Bool, still: Bool) {
        let time = CACurrentMediaTime(), passed = Float(min(0.1, max(0, time - before)))
        before = time
        // A quiet song and a loud one move the lights alike.
        loudest = max(bass, loudest * 0.9985, 0.02)
        let kick: Float = still || !playing ? 0 : hears ? powf(min(1, bass / loudest), 2.2) : 0.18 + 0.12 * Float(sin(time * 1.6))
        beat += (kick - beat) * (1 - expf(-passed * (kick > beat ? 16 : 5)))
        // The walk is even: the lights answer the song, the feet don't.
        let wanted: Float = still ? 0.12 : playing ? 0.95 : 0.1
        speed += (wanted - speed) * min(1, passed * 2.5)
        travel += speed * passed
        if travel > 1500 { travel = 40 }

        if slow { odd.toggle(); if odd { return } }
        guard !busy, bounds.width > 1, window != nil, let pipeline = pipelines[world.rawValue], let queue else { return }
        let scale = min(window?.backingScaleFactor ?? 2, 2) * Self.shares[rung]
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if drawableSize != size { drawableSize = size }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        uniforms.move = SIMD4<Float>(Float(time.truncatingRemainder(dividingBy: 600)), travel, beat, min(1, bass))
        uniforms.size = SIMD4<Float>(Float(size.width), Float(size.height), Float(min(1, (time - came) / 0.7)), 0)
        var sent = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&sent, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        busy = true
        buffer.addCompletedHandler { [weak self] done in
            let took = done.gpuEndTime - done.gpuStartTime
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.judge(took)
            }
        }
        buffer.present(drawable)
        buffer.commit()
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    #define at2(y, x) atan2(y, x)

    struct Env { float t; float go; float beat; float lev; float px; float3 ac; };

    float h1(float n) { return fract(sin(n * 127.1) * 43758.5453); }
    float h2(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    float vnoise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(h2(i), h2(i + float2(1.0, 0.0)), f.x), mix(h2(i + float2(0.0, 1.0)), h2(i + float2(1.0, 1.0)), f.x), f.y);
    }
    float cloudy(float2 p) { return vnoise(p) * 0.5 + vnoise(p * 2.1 + 7.0) * 0.27 + vnoise(p * 4.3 + 19.0) * 0.14 + vnoise(p * 8.7 + 3.0) * 0.07; }
    float rep(float x, float c) { return x - c * floor(x / c); }
    // A stripe from a to b along x, its edges as soft as a pixel is wide there.
    float band(float x, float a, float b, float w) { return smoothstep(a - w, a + w, x) * (1.0 - smoothstep(b - w, b + w, x)); }
    float2 turn(float2 p, float a) { float c = cos(a), s = sin(a); return float2(p.x * c - p.y * s, p.x * s + p.y * c); }
    float boxd(float3 p, float3 b) { float3 q = abs(p) - b; return length(max(q, float3(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0); }

    #if WORLD == 3
    // The sea under the moon.
    float swell(float2 p, float t, int octaves) {
        float h = 0.0, a = 0.34, f = 0.42;
        for (int i = 0; i < octaves; i++) {
            float2 dir = float2(cos(float(i) * 1.9 + 0.4), sin(float(i) * 1.9 + 0.4));
            h += a * (1.0 - abs(sin(dot(p, dir) * f + t * (0.5 + float(i) * 0.17))));
            a *= 0.46; f *= 1.95; p += h * 0.35;
        }
        return h;
    }
    float3 mirrored(float3 rd, Env e) {
        float up = max(rd.y, 0.0);
        float3 col = mix(float3(0.10, 0.20, 0.33), float3(0.008, 0.016, 0.05), sqrt(clamp(up * 1.7, 0.0, 1.0)));
        float m = max(dot(rd, float3(0.2061, 0.2811, 0.9371)), 0.0), m2 = m * m, m8 = m2 * m2 * m2 * m2;
        return col + float3(0.45, 0.58, 0.85) * m8 * m8 * m8 * 0.2 * (1.0 + e.beat * 0.5);
    }
    float3 heaven(float3 rd, Env e) {
        float up = max(rd.y, 0.0);
        float3 col = mix(float3(0.10, 0.20, 0.33), float3(0.008, 0.016, 0.05), pow(clamp(up * 1.7, 0.0, 1.0), 0.55));
        float3 moon = normalize(float3(0.22, 0.30, 1.0));
        float m = dot(rd, moon);
        float disc = smoothstep(0.99895, 0.99912, m);
        col += float3(1.0, 0.95, 0.84) * disc * (0.85 + 0.3 * vnoise(rd.xy * 60.0));
        col += float3(0.45, 0.58, 0.85) * (pow(max(m, 0.0), 700.0) * 0.6 + pow(max(m, 0.0), 24.0) * 0.17) * (1.0 + e.beat * 0.5);
        float2 s = rd.xy / (abs(rd.z) + 0.2) * 95.0, c = floor(s);
        float star = step(0.975, h2(c)) * smoothstep(0.32, 0.0, length(fract(s) - 0.5));
        float cl = smoothstep(0.42, 0.85, cloudy(rd.xz / (rd.y + 0.14) * 0.75 + e.go * 0.012));
        col += star * up * 2.2 * (0.6 + 0.4 * sin(e.t * 2.0 + h2(c) * 40.0)) * (1.0 - cl) * (1.0 - disc);
        return mix(col, float3(0.13, 0.19, 0.30) * (0.45 + pow(max(m, 0.0), 9.0) * 1.7), cl * 0.6 * smoothstep(0.0, 0.12, rd.y));
    }
    float3 render(float2 uv, Env e) {
        float3 ro = float3(0.0, 2.05 + sin(e.go * 0.5) * 0.12, e.go * 0.55);
        float3 rd = normalize(float3(uv.x, uv.y - 0.01, 1.1));
        rd.xy = turn(rd.xy, sin(e.go * 0.3) * 0.018);
        if (rd.y > 0.012) return heaven(rd, e);
        float t = e.go * 0.9, travel = max((1.0 - ro.y) / min(rd.y, -0.012), 0.0);
        // The water is found in a few guesses, each from the height at the last one, not by walking.
        float far = (0.15 - ro.y) / min(rd.y, -0.012);
        travel = (0.55 - ro.y) / min(rd.y, -0.012);
        for (int i = 0; i < 6; i++) {
            float3 q = ro + rd * travel;
            travel = clamp(travel + (q.y - swell(q.xz, t, 3) + 0.045) * min(0.62 / max(-rd.y, 0.05), 7.0) * 0.62, 0.4, far);
        }
        travel = min(travel, 110.0);
        float3 p = ro + rd * travel;
        float k = 0.012 + travel * 0.007;
        float3 n = normalize(float3(swell(p.xz - float2(k, 0.0), t, 5) - swell(p.xz + float2(k, 0.0), t, 5), 2.0 * k, swell(p.xz - float2(0.0, k), t, 5) - swell(p.xz + float2(0.0, k), t, 5)));
        n = normalize(mix(n, float3(0.0, 1.0, 0.0), clamp(travel / 95.0, 0.0, 0.85)));
        float3 r = reflect(rd, n); r.y = abs(r.y) + 0.01; r = normalize(r);
        float fres = 0.03 + 0.97 * pow(1.0 - max(dot(n, -rd), 0.0), 5.0);
        float3 deep = mix(float3(0.004, 0.022, 0.045), float3(0.02, 0.13, 0.17), clamp(p.y * 1.1, 0.0, 1.0));
        float3 col = mix(deep, mirrored(r, e), fres);
        float3 moon = normalize(float3(0.22, 0.30, 1.0));
        col += float3(0.85, 0.88, 1.0) * pow(max(dot(r, moon), 0.0), 170.0) * (0.75 + e.beat * 1.2);
        col += mix(float3(0.05, 0.6, 0.7), e.ac, 0.35) * smoothstep(0.52, 0.85, p.y) * (0.05 + e.beat * 0.32) * exp(-travel * 0.06);
        return mix(col, mirrored(normalize(float3(rd.x, 0.012, rd.z)), e), smoothstep(35.0, 108.0, travel));
    }
    #endif

    float3 finish(float2 uv, float2 screen, Env e) {
        float3 c = render(uv, e);
        c *= 1.0 - 0.26 * dot(uv, uv);
        c = c * (2.51 * c + 0.03) / (c * (2.43 * c + 0.59) + 0.14);
        c = pow(clamp(c, 0.0, 1.0), float3(0.68));
        return c + (h2(screen + fract(e.t) * 61.0) - 0.5) * 0.012;
    }

    struct Sent { float4 move; float4 size; float4 accent; };
    struct Out { float4 place [[position]]; };

    vertex Out world_vertex(uint id [[vertex_id]]) {
        float2 p = float2(float((id << 1) & 2), float(id & 2));
        Out o;
        o.place = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }

    fragment float4 world_fragment(Out in [[stage_in]], constant Sent& sent [[buffer(0)]]) {
        Env e;
        e.t = sent.move.x; e.go = sent.move.y; e.beat = sent.move.z; e.lev = sent.move.w; e.px = 1.0 / sent.size.y; e.ac = sent.accent.xyz;
        float2 uv = (in.place.xy - 0.5 * sent.size.xy) / sent.size.y;
        uv.y = -uv.y;
        return float4(finish(uv, in.place.xy, e) * sent.size.z, 1.0);
    }
    """
}

// MARK: What each part of the sound is doing

// The last moments of the song, kept as they pass, and how loud each pitch in them is.
final class AshaSpectrum {
    static let shared = AshaSpectrum()
    static let bands = 44
    private static let size = 2048
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: AshaSpectrum.size)
    private var at = 0, rate = 48_000.0, first = 0.0, heard = 0.0
    private var lock = os_unfair_lock()
    private let plan = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
    private var window = [Float](repeating: 0, count: AshaSpectrum.size)
    private var strongest: Float = 0.001

    private init() {
        ring.initialize(repeating: 0, count: Self.size)
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
    }

    // From the audio thread: never waits, never allocates. The listening modes hear the song
    // before anyone else, so while they do, the meter's copy is left out.
    func take(_ list: UnsafePointer<AudioBufferList>, rate: Double, modes: Bool) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        let time = CACurrentMediaTime()
        if modes { first = time } else if time - first < 0.5 { return }
        guard let buffer = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)).first,
              let data = buffer.mData?.assumingMemoryBound(to: Float.self), buffer.mNumberChannels > 0 else { return }
        let step = Int(buffer.mNumberChannels), frames = Int(buffer.mDataByteSize) / (4 * step)
        self.rate = rate
        heard = time
        for i in 0..<frames {
            ring[at] = step > 1 ? (data[i * step] + data[i * step + 1]) * 0.5 : data[i]
            at = (at + 1) & (Self.size - 1)
        }
    }

    // One number from 0 to 1 for each band, low to high; nil when nothing has been heard lately.
    func bars() -> [Float]? {
        let size = Self.size, half = size / 2
        var samples = [Float](repeating: 0, count: size)
        os_unfair_lock_lock(&lock)
        let fresh = CACurrentMediaTime() - heard < 0.4, rate = self.rate
        for i in 0..<size { samples[i] = ring[(at + i) & (size - 1)] }
        os_unfair_lock_unlock(&lock)
        guard fresh, let plan else { return nil }
        vDSP_vmul(samples, 1, window, 1, &samples, 1, vDSP_Length(size))
        var real = [Float](repeating: 0, count: half), imaginary = real, power = real
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                samples.withUnsafeBufferPointer { s in
                    s.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
                }
                vDSP_fft_zrip(plan, &split, 1, 11, FFTDirection(kFFTDirection_Forward))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        power[0] = 0
        var out = [Float](repeating: 0, count: Self.bands), most: Float = 0
        let low = 45.0, high = min(11_000, rate * 0.45), step = pow(high / low, 1 / Double(Self.bands))
        for band in 0..<Self.bands {
            let from = low * pow(step, Double(band)), place = from / rate * Double(size), end = place * step
            var value: Float = 0
            if end - place < 1.5 {
                // A band narrower than what the transform can tell apart lies between two of its values.
                let i = min(half - 2, Int(place)), part = Float(place - Double(i))
                value = sqrtf(power[i]) * (1 - part) + sqrtf(power[i + 1]) * part
            } else {
                for i in Int(place)...min(half - 1, Int(end)) { value = max(value, sqrtf(power[i])) }
            }
            // High sounds carry less; lifted, they are as lively as the kick.
            out[band] = value * Float(pow(from / low, 0.55))
            most = max(most, out[band])
        }
        strongest = max(most, strongest * 0.996, 0.5)
        for band in 0..<Self.bands { out[band] = powf(min(1, out[band] / strongest), 0.85) }
        return out
    }
}

// The cover in the middle, and around it a crown of columns the way music videos have worn it for
// ages: sharp, shaking with the kick, in the colors of the place. A
// circle, a triangle, or a rainbow the way it was in 2014.
final class AshaRingView: NSView {
    enum Shape: Int {
        case circle, triangle, none, party
        var next: Shape { [.circle: .triangle, .triangle: .party, .party: .none][self] ?? .circle }
    }
    private let cover = CALayer(), rim = CAShapeLayer(), cut = CAShapeLayer()
    private let colors = CAGradientLayer(), light = CAGradientLayer(), body = CAGradientLayer()
    private let columns = CAShapeLayer(), edge = CAShapeLayer(), inside = CAShapeLayer(), lines = CALayer()
    private var world = AshaWorld.neon
    private var heights = [Float](repeating: 0, count: AshaSpectrum.bands)
    private static let key = "asha-world-ring-shape"
    static var shape: Shape {
        get { Shape(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .circle }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for gradient in [body, light, colors] {
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
        }
        body.opacity = 0.3
        light.opacity = 0.25
        for shape in [columns, edge] { shape.fillColor = nil; shape.strokeColor = .white; shape.lineJoin = .round; lines.addSublayer(shape) }
        columns.lineCap = .butt
        inside.fillColor = .white
        colors.mask = lines
        body.mask = inside
        let wide = CAShapeLayer()
        wide.fillColor = nil; wide.strokeColor = .white; wide.lineJoin = .round
        light.mask = wide
        cover.contentsGravity = .resizeAspectFill
        cover.backgroundColor = NSColor(white: 0.06, alpha: 1).cgColor
        cover.mask = cut
        rim.fillColor = nil
        rim.strokeColor = NSColor(white: 1, alpha: 0.9).cgColor
        rim.lineJoin = .round
        for part in [light, body, colors, cover, rim] { layer?.addSublayer(part) }
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setCover(_ image: NSImage?) { cover.contents = image }
    func turn() { Self.shape = Self.shape.next; setWorld(world) }

    // The light of the place itself, so the crown belongs there: neon, moon, sunset, fire.
    func setWorld(_ world: AshaWorld) {
        let tones: [Int]
        switch world {
        case .neon: tones = [0xFF2D95, 0xB04DFF, 0x3D7BFF, 0x19E3FF, 0x3D7BFF, 0xB04DFF, 0xFF2D95]
        case .sea: tones = [0x9FD0FF, 0xEAF6FF, 0x6FA8E8, 0xEAF6FF, 0x9FD0FF]
        case .drive: tones = [0xFF5E7E, 0xFF9A4D, 0xFFE0A0, 0xFF9A4D, 0xFF5E7E]
        case .basement: tones = [0xC8963C, 0xFFE2A0, 0x8E9A4A, 0xFFE2A0, 0xC8963C]
        case .hall: tones = [0xFF6A12, 0xFFB347, 0xFFE3A8, 0xFFB347, 0xFF6A12]
        }
        self.world = world
        let party = Self.shape == .party, rainbow = [0xFF2D6F, 0xFF7A1A, 0xFFE01A, 0x35F04A, 0x16E6E0, 0x2E7BFF, 0xB03BFF, 0xFF2D6F]
        let colors = (party ? rainbow : tones).map { NSColor(red: CGFloat($0 >> 16 & 255) / 255, green: CGFloat($0 >> 8 & 255) / 255, blue: CGFloat($0 & 255) / 255, alpha: 1).cgColor }
        for gradient in [body, light, self.colors] { gradient.colors = colors }
    }

    // A point on the way from the middle below, up one side, to the top, and which way is out there.
    private static func place(_ part: CGFloat, _ shape: Shape, _ size: CGFloat) -> (at: CGPoint, out: CGVector) {
        if shape != .triangle {
            let angle = (part - 0.5) * .pi
            return (CGPoint(x: cos(angle) * size, y: sin(angle) * size), CGVector(dx: cos(angle), dy: sin(angle)))
        }
        let half = size * 1.24, low = -size * 0.80, high = low + half * 1.732, turn = CGFloat(1) / 3
        if part < turn { return (CGPoint(x: half * part / turn, y: low), CGVector(dx: 0, dy: -1)) }
        let up = (part - turn) / (1 - turn)
        return (CGPoint(x: half * (1 - up), y: low + (high - low) * up), CGVector(dx: 0.866, dy: 0.5))
    }

    // Between the bands the crown is a curve, so a loud note is a hump and not a single stick.
    private func height(_ part: CGFloat) -> CGFloat {
        let place = part * CGFloat(heights.count - 1), i = min(heights.count - 2, max(0, Int(place))), t = place - CGFloat(i)
        func at(_ k: Int) -> CGFloat { CGFloat(heights[min(heights.count - 1, max(0, k))]) }
        let a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2)
        return max(0, b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a))))
    }

    func step(beat: Float, playing: Bool, still: Bool) {
        let sound = playing && !still ? AshaSpectrum.shared.bars() : nil, time = CACurrentMediaTime()
        for i in heights.indices {
            // Nothing heard: a slow breath, so it doesn't pretend to know the song.
            let wanted = sound.map { powf($0[i], 1.35) } ?? (still || !playing ? 0.01 : 0.05 + 0.04 * Float(sin(time * 1.4 + Double(i) * 0.35)))
            heights[i] += (wanted - heights[i]) * (wanted > heights[i] ? 0.72 : 0.2)
        }
        let side = min(bounds.width, bounds.height), shape = Self.shape
        guard side > 1, shape != .none else { return }
        let kick = still ? 0 : CGFloat(beat), shake = kick * kick * side * (shape == .party || world == .basement ? 0.016 : 0.007)
        let middle = CGPoint(x: bounds.midX + CGFloat.random(in: -1...1) * shake, y: bounds.midY + CGFloat.random(in: -1...1) * shake)
        let radius = side * 0.255 * (1 + kick * 0.13), most = side * 0.21, count = 84
        let sticks = CGMutablePath(), tips = CGMutablePath(), hole = CGMutablePath()
        var right: [(CGPoint, CGPoint)] = []
        for i in 0...count {
            let part = CGFloat(i) / CGFloat(count), spot = Self.place(part, shape, radius), long = side * 0.006 + most * height(part)
            right.append((spot.at, CGPoint(x: spot.at.x + spot.out.dx * long, y: spot.at.y + spot.out.dy * long)))
        }
        for way in [CGFloat(1), -1] {
            for (i, stick) in right.enumerated() where way > 0 || (i > 0 && i < count) {
                sticks.move(to: CGPoint(x: middle.x + stick.0.x * way, y: middle.y + stick.0.y))
                sticks.addLine(to: CGPoint(x: middle.x + stick.1.x * way, y: middle.y + stick.1.y))
            }
        }
        // All the way round: up the right side and down the left.
        for (path, tip) in [(tips, true), (hole, false)] {
            for (i, stick) in right.enumerated() {
                let point = tip ? stick.1 : stick.0, at = CGPoint(x: middle.x + point.x, y: middle.y + point.y)
                if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
            }
            for stick in right.reversed() { let point = tip ? stick.1 : stick.0; path.addLine(to: CGPoint(x: middle.x - point.x, y: middle.y + point.y)) }
            path.closeSubpath()
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for part in [colors, light, body, lines, columns, edge, inside, rim] as [CALayer] { part.frame = bounds }
        // The colors walk round, slowly.
        let turn = time * 0.25, end = CGPoint(x: 0.5 + 0.5 * sin(turn), y: 0.5 - 0.5 * cos(turn))
        for gradient in [colors, light, body] { gradient.endPoint = end }
        columns.path = sticks
        columns.lineWidth = max(1.2, radius * .pi / CGFloat(count) * 0.55)
        edge.path = tips
        edge.lineWidth = max(1.5, side * 0.0035)
        inside.path = tips
        if let wide = light.mask as? CAShapeLayer { wide.frame = bounds; wide.path = tips; wide.lineWidth = side * 0.022 }
        let box = hole.boundingBox
        cover.frame = box
        var move = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        cut.frame = CGRect(origin: .zero, size: box.size)
        cut.path = hole.copy(using: &move)
        rim.path = hole
        rim.lineWidth = max(1.5, side * 0.004)
        CATransaction.commit()
    }
}

// What hangs in the air: snow over the sea, sparks and ash in the hall, dust in the lights. It
// drifts by itself and rushes at you with the kick.
final class AshaAirView: NSView {
    private struct Speck { var x, y, z, size, turn: CGFloat; var kind: Int; let layer: CALayer }
    private var specks: [Speck] = [], world = AshaWorld.neon, before = 0.0
    private static let dots: [CGImage] = [(0.08, 1.0), (0.45, 1.0)].compactMap { hard, light in
        let side = 48
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(red: 1, green: 1, blue: 1, alpha: light), CGColor(red: 1, green: 1, blue: 1, alpha: light * 0.5), CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray, locations: [0, hard, 1]) else { return nil }
        context.drawRadialGradient(fade, startCenter: CGPoint(x: 24, y: 24), startRadius: 0, endCenter: CGPoint(x: 24, y: 24), endRadius: 24, options: [])
        return context.makeImage()
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        setAccessibilityElement(false)
        for i in 0..<170 {
            let dot = CALayer()
            dot.contents = Self.dots.isEmpty ? nil : Self.dots[i % Self.dots.count]
            dot.contentsGravity = .resize
            layer?.addSublayer(dot)
            specks.append(Speck(x: .random(in: -1...1), y: .random(in: -1...1), z: .random(in: 0.12...1), size: .random(in: 0.5...1.5), turn: .random(in: 0...6.28), kind: i % 5, layer: dot))
        }
        setWorld(.neon)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setWorld(_ next: AshaWorld) {
        world = next
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for speck in specks {
            let tone: NSColor
            switch next {
            case .neon: tone = [NSColor(red: 1, green: 0.55, blue: 0.85, alpha: 1), NSColor(red: 0.6, green: 0.85, blue: 1, alpha: 1), .white, .white, NSColor(red: 0.8, green: 0.65, blue: 1, alpha: 1)][speck.kind]
            case .sea: tone = .white
            case .basement: tone = NSColor(red: 0.95, green: 0.88, blue: 0.66, alpha: 1)
            case .drive: tone = NSColor(red: 1, green: 0.86, blue: 0.6, alpha: 1)
            case .hall: tone = speck.kind < 2 ? NSColor(white: 0.62, alpha: 1) : NSColor(red: 1, green: 0.5, blue: 0.12, alpha: 1)
            }
            // The dot is white; a filterless tint is a colored layer cut by it.
            let mask = CALayer()
            mask.contents = speck.layer.contents ?? speck.layer.mask?.contents
            speck.layer.contents = nil
            speck.layer.mask = mask
            speck.layer.backgroundColor = tone.cgColor
        }
        CATransaction.commit()
    }

    func step(beat: Float, playing: Bool, still: Bool) {
        let time = CACurrentMediaTime(), passed = CGFloat(min(0.05, max(0, time - before)))
        before = time
        guard !still, bounds.width > 1 else { return }
        let kick = CGFloat(beat), rush = playing ? 0.05 + kick * kick * 0.9 : 0.02, wide = bounds.width * 0.6, high = bounds.height * 0.6
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for i in specks.indices {
            var speck = specks[i]
            let sway = CGFloat(sin(time * 0.7 + Double(speck.turn)))
            switch world {
            case .sea: speck.y -= passed * 0.11 * speck.size; speck.x += passed * 0.05 * sway
            case .hall:
                if speck.kind < 2 { speck.y -= passed * 0.05; speck.x += passed * 0.06 * sway } else { speck.y += passed * 0.13 * speck.size; speck.x += passed * 0.08 * sway }
            default: speck.y += passed * 0.02 * sway; speck.x += passed * 0.03 * CGFloat(cos(time * 0.5 + Double(speck.turn)))
            }
            speck.z -= passed * rush
            if speck.y < -1.1 { speck.y = 1.1 } else if speck.y > 1.1 { speck.y = -1.1 }
            if speck.z < 0.1 { speck.z = 1; speck.x = .random(in: -1...1); speck.y = .random(in: -1...1) }
            let near = 0.42 / speck.z, x = bounds.midX + speck.x * wide * near, y = bounds.midY + speck.y * high * near
            let size = min(26, max(2, 5.5 * speck.size * near)) * (world == .sea ? 1.25 : 1)
            // Comes out of the distance, and leaves before it is a blot on the glass.
            let seen = min(1, (1 - speck.z) * 5) * min(1, (speck.z - 0.1) * 9)
            let flicker = world == .hall && speck.kind >= 2 ? 0.6 + 0.4 * CGFloat(sin(time * 9 + Double(speck.turn) * 5)) : 1
            speck.layer.frame = CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
            speck.layer.mask?.frame = CGRect(x: 0, y: 0, width: size, height: size)
            speck.layer.opacity = Float(seen * flicker * (0.5 + kick * 0.5))
            specks[i] = speck
        }
        CATransaction.commit()
    }
}


// MARK: The places built of triangles

// A street, a road by the sea and a hall, each from its list in worlds. Their blocks go round for
// ever: what is behind the walker moves to the front. Each block is one shape with a part for
// every picture, and its light is painted on, so a whole place costs the card very little.
final class AshaPlaceView: SCNView {
    let place: String
    private var walk: AshaWalk?
    private static let builder = DispatchQueue(label: "asha.places", qos: .userInitiated)

    init(_ place: String) {
        self.place = place
        super.init(frame: .zero, options: nil)
        antialiasingMode = .multisampling2X
        preferredFramesPerSecond = 60
        allowsCameraControl = false
        autoenablesDefaultLighting = false
        backgroundColor = .black
        setAccessibilityElement(false)
        Self.builder.async { [weak self] in
            guard let walk = AshaWalk(place) else { NSLog("Asha: %@ is missing from the app", place); return }
            DispatchQueue.main.async {
                guard let self else { return }
                self.walk = walk
                self.scene = walk.scene
                self.pointOfView = walk.eye
                self.delegate = walk
                self.isPlaying = true
                self.rendersContinuously = true
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // Half again the size in points is sharp enough in motion, and half the work of a full Retina picture.
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); size() }
    override func layout() { super.layout(); size() }
    private func size() { layer?.contentsScale = min(window?.backingScaleFactor ?? 2, 1.5) }

    func step(beat: Float, playing: Bool, still: Bool) {
        walk?.beat = still ? 0 : beat
        walk?.pace = still ? 0.1 : playing ? 1 : 0.12
    }
}

private final class AshaWalk: NSObject, SCNSceneRendererDelegate {
    let scene = SCNScene(), eye = SCNNode()
    // Written by the view, read on SceneKit's own thread; a value one frame old does no harm.
    var beat: Float = 0, pace: Float = 0.12
    private var blocks: [SCNNode] = [], lamps: [(material: SCNMaterial, gain: CGFloat)] = [], cars: [(node: SCNNode, pace: Double)] = [], flames: SCNMaterial?
    private var before = 0.0, speed = 0.12, way = 0.0
    private let camera = SCNCamera(), street: Street
    private var people: [(node: SCNNode, turn: Double, own: Double)] = [], cord: SCNNode?, bulb: SCNLight?, fill: SCNLight?, glass: SCNMaterial?, dark = 0.0, swing = 0.0

    private struct Street: Decodable {
        struct Item: Decodable { var k: String; var t: String?; var p: [Double]?; var s: [Double]?; var u: [Double]?; var v: [Double]?; var o: [Double]?; var g: Double?; var e: String?; var c: String?; var r: Double?; var a: Double?; var tris: [Float]? }
        struct Floor: Decodable { var t: String; var scale: Double; var mirror: Double }
        struct Look: Decodable { var fog: [Mixed]; var sky: String; var height: Double; var pace: Double; var floor: Floor; var bloom: [Double]; var rain: Int?; var lanes: [Double]?; var sway: Double; var env: [Mixed]?; var lit: Int? }
        var depth: Double
        var `repeat`: Int
        var blocks: [[Item]]
        var cars: [[Mixed]]
        // People: shapes with their own normals, and where each stands: shape, x, z, turn, own beat.
        var kinds: [[Float]]?
        var crowd: [[Double]]?
        var set: Look
    }
    // Lists where a name stands beside its numbers.
    private struct Mixed: Decodable {
        var text = "", number = 0.0
        init(from decoder: Decoder) throws {
            let one = try decoder.singleValueContainer()
            if let value = try? one.decode(Double.self) { number = value } else { text = try one.decode(String.self) }
        }
    }
    private struct Machine: Decodable {
        struct Part: Decodable { var name: String; var count: Int; var at: Int; var indices: Int; var indexAt: Int }
        struct Light: Decodable { var p: [Double]; var c: String; var r: Double; var a: Double; var back: Int? }
        var parts: [Part]
        var halos: [Light]
    }
    private struct Part { var points: [SCNVector3] = [], places: [CGPoint] = [], colors: [Float] = [] }

    init?(_ place: String) {
        guard let folder = Bundle.main.url(forResource: "worlds", withExtension: nil),
              let data = try? Data(contentsOf: folder.appendingPathComponent(place + ".json")), let street = try? JSONDecoder().decode(Street.self, from: data) else { return nil }
        self.street = street
        super.init()
        let look = street.set
        func picture(_ name: String) -> NSImage? { NSImage(contentsOf: folder.appendingPathComponent(name + (name == "halo" || name == "flame" ? ".png" : ".jpg"))) }
        var materials: [String: SCNMaterial] = [:]
        // A key is a picture, then how bright, then how solid: n1*1.3, tiles*1*0.8.
        func material(_ key: String) -> SCNMaterial {
            if let made = materials[key] { return made }
            let made = SCNMaterial(), words = key.components(separatedBy: "*"), name = words[0], soft = name == "halo" || name == "flame"
            let gain = words.count > 1 ? Double(words[1]) ?? 1 : 1, solid = words.count > 2 ? Double(words[2]) ?? 1 : 1
            made.lightingModel = look.lit == 1 && !soft ? .lambert : .constant
            made.isDoubleSided = true
            if name == "plain" { made.diffuse.contents = NSColor.white }
            else {
                made.diffuse.contents = picture(name)
                made.diffuse.wrapS = .repeat
                made.diffuse.wrapT = .repeat
                made.diffuse.mipFilter = .linear
                made.diffuse.maxAnisotropy = 8
            }
            if soft { made.blendMode = .alpha; made.writesToDepthBuffer = false }
            if solid < 1 { made.transparency = CGFloat(solid) }
            if gain != 1 { made.diffuse.intensity = CGFloat(gain) }
            if gain > 1.2 { lamps.append((made, CGFloat(gain))) }
            if name == "flame" { flames = made }
            materials[key] = made
            return made
        }
        var shapes: [[(SCNGeometry, Int)]] = []
        for items in street.blocks {
            var solid: [String: Part] = [:], clear: [String: Part] = [:], halos = Part()
            for item in items {
                switch item.k {
                case "box": Self.box(item, into: &solid, whole: look.lit == 1)
                case "mesh": Self.mesh(item, solid: &solid, clear: &clear)
                default: Self.halo(item, into: &halos)
                }
            }
            var made: [(SCNGeometry, Int)] = []
            let keys = solid.keys.sorted()
            if let shape = Self.shape(keys.map { solid[$0]! }, lit: look.lit == 1) { shape.materials = keys.map(material); made.append((shape, 0)) }
            for key in clear.keys.sorted() { if let shape = Self.shape([clear[key]!], lit: look.lit == 1) { shape.materials = [material(key)]; made.append((shape, key.hasPrefix("flame") ? 9 : 1)) } }
            if let shape = Self.shape([halos]) { shape.materials = [material("halo")]; made.append((shape, 10)) }
            shapes.append(made)
        }
        for i in 0..<street.repeat {
            let block = SCNNode()
            for (shape, order) in shapes[i % shapes.count] { let node = SCNNode(geometry: shape); node.renderingOrder = order; block.addChildNode(node) }
            block.position.z = CGFloat(-Double(i) * street.depth)
            scene.rootNode.addChildNode(block)
            blocks.append(block)
        }
        if let lanes = look.lanes, lanes.count == 2 { park(lanes, folder, material("halo")) }
        if let env = look.env, env.count == 2 {
            scene.lightingEnvironment.contents = picture(env[0].text)
            scene.lightingEnvironment.intensity = CGFloat(env[1].number)
        }

        let floor = SCNFloor(), road = SCNMaterial()
        floor.reflectivity = CGFloat(look.floor.mirror)
        floor.reflectionFalloffEnd = 0
        floor.reflectionResolutionScaleFactor = 0.4
        road.lightingModel = .constant
        road.diffuse.contents = picture(look.floor.t)
        road.diffuse.wrapS = .repeat
        road.diffuse.wrapT = .repeat
        road.diffuse.mipFilter = .linear
        road.diffuse.contentsTransform = SCNMatrix4MakeScale(CGFloat(look.floor.scale), CGFloat(look.floor.scale), 1)
        floor.firstMaterial = road
        let ground = SCNNode(geometry: floor)
        ground.position.y = -0.03
        scene.rootNode.addChildNode(ground)

        scene.background.contents = picture(look.sky)
        if look.fog.count == 3 {
            let haze = Int(look.fog[0].text.dropFirst(), radix: 16) ?? 0
            scene.fogColor = NSColor(red: CGFloat(haze >> 16 & 255) / 255, green: CGFloat(haze >> 8 & 255) / 255, blue: CGFloat(haze & 255) / 255, alpha: 1)
            scene.fogStartDistance = CGFloat(look.fog[1].number)
            scene.fogEndDistance = CGFloat(look.fog[2].number)
            scene.fogDensityExponent = 1
        }
        camera.fieldOfView = 58
        camera.projectionDirection = .vertical
        camera.zNear = 0.1
        camera.zFar = 200
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomThreshold = CGFloat(look.bloom[2])
        camera.bloomIntensity = CGFloat(look.bloom[0])
        camera.bloomBlurRadius = 14
        eye.camera = camera
        eye.position = SCNVector3(0, look.height, 0)
        eye.eulerAngles.x = 0.053
        scene.rootNode.addChildNode(eye)
        if look.rain == 1 { rain() }
        if look.lit == 1 { hang(material("halo")) }
    }

    // One lamp on a cord. Everything here is lit by it alone, so when it swings the shadows go
    // round the walls.
    private func hang(_ halo: SCNMaterial) {
        let cord = SCNNode(), lamp = SCNNode(), light = SCNLight(), fill = SCNLight(), around = SCNLight(), ball = SCNSphere(radius: 0.055), glass = SCNMaterial()
        cord.position = SCNVector3(0, 3.4, 0)
        let wire = SCNNode(geometry: SCNCylinder(radius: 0.012, height: 0.85))
        wire.geometry?.firstMaterial?.lightingModel = .constant
        wire.geometry?.firstMaterial?.diffuse.contents = NSColor(white: 0.03, alpha: 1)
        wire.position.y = -0.42
        wire.castsShadow = false
        glass.lightingModel = .constant
        glass.diffuse.contents = NSColor(red: 1, green: 0.88, blue: 0.62, alpha: 1)
        glass.diffuse.intensity = 3
        ball.firstMaterial = glass
        lamp.position.y = -0.87
        lamp.geometry = ball
        lamp.castsShadow = false
        light.type = .spot
        light.color = NSColor(red: 1, green: 0.85, blue: 0.56, alpha: 1)
        light.spotInnerAngle = 100
        light.spotOuterAngle = 158
        light.attenuationStartDistance = 1.5
        light.attenuationEndDistance = 13
        light.attenuationFalloffExponent = 1.4
        light.castsShadow = true
        light.shadowMapSize = CGSize(width: 1024, height: 1024)
        light.shadowSampleCount = 8
        light.shadowRadius = 4
        light.shadowBias = 4
        light.zNear = 0.2
        light.zFar = 14
        let down = SCNNode()
        down.light = light
        down.eulerAngles.x = -.pi / 2
        lamp.addChildNode(down)
        fill.type = .omni
        fill.color = NSColor(red: 1, green: 0.84, blue: 0.55, alpha: 1)
        fill.attenuationStartDistance = 0.5
        fill.attenuationEndDistance = 9
        let near = SCNNode()
        near.light = fill
        lamp.addChildNode(near)
        around.type = .ambient
        around.color = NSColor(red: 0.42, green: 0.48, blue: 0.34, alpha: 1)
        around.intensity = 210
        let air = SCNNode()
        air.light = around
        scene.rootNode.addChildNode(air)
        for (size, solid) in [(0.5, 0.55), (1.6, 0.2)] {
            var part = Part()
            Self.card(&part, 0, 0, 0, size, "#ffd27a", solid)
            guard let shape = Self.shape([part]) else { continue }
            shape.materials = [halo]
            let node = SCNNode(geometry: shape), always = SCNBillboardConstraint()
            always.freeAxes = .all
            node.constraints = [always]
            node.castsShadow = false
            node.renderingOrder = 12
            lamp.addChildNode(node)
        }
        cord.addChildNode(wire)
        cord.addChildNode(lamp)
        scene.rootNode.addChildNode(cord)
        self.cord = cord; bulb = light; self.fill = fill; self.glass = glass

        let cloth = SCNMaterial()
        cloth.lightingModel = .lambert
        cloth.isDoubleSided = true
        cloth.diffuse.contents = NSColor.white
        let kinds = (street.kinds ?? []).map { list -> SCNGeometry in
            var points: [SCNVector3] = [], normals: [SCNVector3] = [], colors: [Float] = []
            for i in stride(from: 0, to: list.count - list.count % 9, by: 9) {
                points.append(SCNVector3(list[i], list[i + 1], list[i + 2]))
                normals.append(SCNVector3(list[i + 3], list[i + 4], list[i + 5]))
                colors += [list[i + 6], list[i + 7], list[i + 8], 1]
            }
            let shape = SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals), Self.tint(colors, points.count)],
                                    elements: [SCNGeometryElement(indices: (0..<Int32(points.count)).map { $0 }, primitiveType: .triangles)])
            shape.materials = [cloth]
            return shape
        }
        for one in street.crowd ?? [] where one.count == 5 && kinds.indices.contains(Int(one[0])) {
            let node = SCNNode(geometry: kinds[Int(one[0])])
            node.position = SCNVector3(one[1], 0, one[2])
            node.eulerAngles.y = CGFloat(one[3])
            scene.rootNode.addChildNode(node)
            people.append((node, one[3], one[4]))
        }
    }

    // Among people in a circle: the walker goes round inside it, looking across.
    private func stand(_ time: Double, _ passed: Double) {
        let hit = Double(beat), going = min(1, speed)
        way += passed * (0.05 + going * 0.09)
        swing += passed * (0.6 + going * 1.1)
        let shake = hit * hit * 0.035
        eye.position = SCNVector3(sin(way) * (2.5 - hit * 0.28) + .random(in: -shake...shake), street.set.height + .random(in: -shake...shake), cos(way) * (2.5 - hit * 0.28))
        eye.eulerAngles = SCNVector3(0.035, way + sin(time * 0.31) * 0.07, .random(in: -shake...shake) * 0.35)
        let wide = 0.10 + going * 0.14 + hit * 0.05
        cord?.eulerAngles = SCNVector3(sin(swing * 1.7) * wide, 0, cos(swing * 1.31) * wide * 0.8)
        // The hardest hits put the light out for an instant, and never often.
        if hit > 0.93, time > dark + 2.4, going > 0.5 { dark = time }
        let out = time - dark < 0.075, power = out ? 0.03 : 0.72 + hit * 0.95 + 0.04 * sin(time * 37)
        bulb?.intensity = 1900 * power
        fill?.intensity = 420 * power
        glass?.diffuse.intensity = CGFloat(3 * power)
        for one in people {
            let lean = hit * 0.17 + 0.02 * sin(time * 1.3 + one.own)
            one.node.eulerAngles = SCNVector3(lean, one.turn + 0.05 * sin(time * 0.6 + one.own), 0)
            one.node.position.y = CGFloat(-0.05 * hit * abs(sin(one.own * 3)))
        }
    }

    private func rain() {
        let rain = SCNParticleSystem(), cloud = SCNNode()
        rain.birthRate = 520
        rain.particleLifeSpan = 0.75
        rain.emitterShape = SCNBox(width: 16, height: 1, length: 24, chamferRadius: 0)
        rain.birthLocation = .volume
        rain.birthDirection = .constant
        rain.emittingDirection = SCNVector3(0.04, -1, 0)
        rain.particleVelocity = 17
        rain.particleVelocityVariation = 3
        rain.particleSize = 0.009
        rain.stretchFactor = 0.028
        rain.particleColor = NSColor(red: 0.72, green: 0.78, blue: 1, alpha: 0.28)
        rain.blendMode = .alpha
        rain.isLightingEnabled = false
        rain.isLocal = false
        rain.warmupDuration = 1
        cloud.position = SCNVector3(0, 9, -11)
        cloud.addParticleSystem(rain)
        eye.addChildNode(cloud)
    }

    // One real car in many paints. Those coming keep to their side and show their lamps; those on
    // ours pass us and show the red ones. The model: Car Concept, see worlds/CREDITS.txt.
    private func park(_ lanes: [Double], _ folder: URL, _ glow: SCNMaterial) {
        guard let words = try? Data(contentsOf: folder.appendingPathComponent("car.json")), let machine = try? JSONDecoder().decode(Machine.self, from: words),
              let bytes = try? Data(contentsOf: folder.appendingPathComponent("car.bin")) else { return }
        func surface(_ hex: String, _ metal: Double, _ rough: Double, coat: Bool = false) -> SCNMaterial {
            let made = SCNMaterial(), value = Int(hex.dropFirst(), radix: 16) ?? 0
            made.lightingModel = .physicallyBased
            made.diffuse.contents = NSColor(red: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
            made.metalness.contents = metal
            made.roughness.contents = rough
            if coat { made.clearCoat.contents = 1.0; made.clearCoatRoughness.contents = 0.04 }
            return made
        }
        func lamp(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ power: CGFloat) -> SCNMaterial {
            let made = SCNMaterial()
            made.lightingModel = .constant
            made.diffuse.contents = NSColor(red: red, green: green, blue: blue, alpha: 1)
            made.diffuse.intensity = power
            return made
        }
        let looks: [String: SCNMaterial] = ["trim": surface("#0b0b0e", 0.6, 0.3), "black": surface("#060607", 0, 0.8), "glass": surface("#05060a", 0.9, 0.06), "chrome": surface("#c8c8d0", 1, 0.12),
                                            "rim": surface("#1a1a20", 0.8, 0.3), "tire": surface("#0a0a0b", 0, 0.9), "head": lamp(0.86, 0.93, 1, 2.6), "tail": lamp(1, 0.07, 0.1, 2.2)]
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], elements: [SCNGeometryElement] = []
        bytes.withUnsafeBytes { raw in
            for part in machine.parts {
                let start = Int32(points.count)
                for i in 0..<part.count {
                    func at(_ k: Int) -> CGFloat { CGFloat(raw.loadUnaligned(fromByteOffset: part.at + (i * 3 + k) * 2, as: Int16.self)) / 10_000 }
                    func out(_ k: Int) -> CGFloat { CGFloat(raw.loadUnaligned(fromByteOffset: part.at + part.count * 6 + i * 3 + k, as: Int8.self)) / 127 }
                    points.append(SCNVector3(at(0), at(1), at(2)))
                    normals.append(SCNVector3(out(0), out(1), out(2)))
                }
                elements.append(SCNGeometryElement(indices: (0..<part.indices).map { Int32(bitPattern: raw.loadUnaligned(fromByteOffset: part.indexAt + $0 * 4, as: UInt32.self)) + start }, primitiveType: .triangles))
            }
        }
        let sources = [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals)]
        for (i, paint) in street.cars.enumerated() where paint.count == 3 {
            let coming = i % 2 == 0, holder = SCNNode(), shape = SCNGeometry(sources: sources, elements: elements), coat = surface(paint[0].text, paint[1].number, paint[2].number, coat: true)
            shape.materials = machine.parts.map { looks[$0.name] ?? coat }
            let body = SCNNode(geometry: shape)
            body.eulerAngles.y = coming ? 0 : .pi
            holder.addChildNode(body)
            var halos = Part()
            for light in machine.halos where (light.back == 1) != coming {
                // Seen from where the walker is, whichever way the car faces.
                let turn = coming ? 1.0 : -1.0
                Self.card(&halos, light.p[0] * turn, light.p[1], light.p[2] * turn, light.r * 0.7, light.c, light.a * 0.55)
            }
            if let shape = Self.shape([halos]) {
                shape.materials = [glow]
                let node = SCNNode(geometry: shape)
                node.renderingOrder = 11
                holder.addChildNode(node)
            }
            holder.position = SCNVector3(coming ? lanes[0] : lanes[1], 0, -12 - Double(i) * 13)
            scene.rootNode.addChildNode(holder)
            cars.append((holder, coming ? 5.5 + Double(i) * 0.12 : -(5.2 + Double(i) * 0.1)))
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let passed = before == 0 ? 0 : min(0.1, time - before), look = street.set
        before = time
        speed += (Double(pace) - speed) * min(1, passed * 2)
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        if look.lit == 1 {
            stand(time, passed)
            camera.bloomIntensity = CGFloat(look.bloom[0]) + CGFloat(beat) * CGFloat(look.bloom[1])
            return
        }
        way += speed * look.pace * passed
        eye.position = SCNVector3(sin(way * 0.05) * 0.5, look.height + sin(way * 0.9) * 0.012, -way)
        eye.eulerAngles.y = CGFloat(sin(way * 0.037) * look.sway)
        let round = street.depth * Double(blocks.count)
        for block in blocks where Double(block.position.z) > -way + street.depth { block.position.z -= CGFloat(round) }
        // Their speed goes with ours, so a paused song leaves the road almost still.
        for car in cars {
            var z = Double(car.node.position.z) + (car.pace - (car.pace < 0 ? look.pace - 2.6 : 0)) * passed * speed
            if car.pace > 0, z > -way + 8 { z = -way - 92 - Double.random(in: 0...25) }
            if car.pace < 0, z < -way - 96 { z = -way + 8 + Double.random(in: 0...20) }
            car.node.position.z = CGFloat(z)
        }
        let lift = CGFloat(beat)
        for lamp in lamps { lamp.material.diffuse.intensity = lamp.gain * (1 + lift * 0.35) }
        flames?.diffuse.intensity = 0.95 + 0.14 * CGFloat(sin(time * 11) * sin(time * 7.3)) + lift * 0.5
        camera.bloomIntensity = CGFloat(look.bloom[0]) + lift * CGFloat(look.bloom[1])
    }

    // MARK: Building the shapes

    // Colors in the list are as seen on a screen; the card adds light, so it wants them unfolded.
    private static func light(_ hex: String, _ gain: Double) -> [Float] {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        return [value >> 16 & 255, value >> 8 & 255, value & 255].map { part in
            let x = Double(part) / 255
            return Float((x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)) * gain)
        }
    }

    private static func quad(_ part: inout Part, _ a: SCNVector3, _ b: SCNVector3, _ c: SCNVector3, _ d: SCNVector3, u: Double, v: Double, from: [Double], color: [Float]) {
        // a b c d: below left, below right, above right, above left, as seen from outside.
        part.points += [a, b, c, d]
        part.places += [CGPoint(x: from[0], y: v + from[1]), CGPoint(x: from[0] + u, y: v + from[1]), CGPoint(x: from[0] + u, y: from[1]), CGPoint(x: from[0], y: from[1])]
        for _ in 0..<4 { part.colors += color }
    }

    private static func box(_ item: Street.Item, into parts: inout [String: Part], whole: Bool = false) {
        guard let s = item.s, let look = item.t, let p = item.p, p.count == 3, s.count == 3 else { return }
        let x0 = p[0] - s[0] / 2, x1 = p[0] + s[0] / 2, y0 = p[1] - s[1] / 2, y1 = p[1] + s[1] / 2, z0 = p[2] - s[2] / 2, z1 = p[2] + s[2] / 2
        let gain = item.g ?? 1, from = item.o ?? [0, 0], front = item.u ?? [1, 1], side = item.v ?? [1, 1]
        func at(_ x: Double, _ y: Double, _ z: Double) -> SCNVector3 { SCNVector3(x, y, z) }
        func put(_ look: String, _ gain: Double, _ a: SCNVector3, _ b: SCNVector3, _ c: SCNVector3, _ d: SCNVector3, _ span: [Double]) {
            let plain = look.hasPrefix("#")
            quad(&parts[plain ? "plain" : gain == 1 ? look : "\(look)*\(gain)", default: Part()], a, b, c, d, u: span[0], v: span[1], from: from, color: plain ? light(look, gain) + [1] : [1, 1, 1, 1])
        }
        put(look, gain, at(x0, y0, z1), at(x1, y0, z1), at(x1, y1, z1), at(x0, y1, z1), front)
        let edge = item.e ?? look, edgeGain = item.e == nil ? gain : 1
        // Only the side towards the street is ever seen, and both of what hangs over it.
        if whole || p[0] < 1 { put(edge, edgeGain, at(x1, y0, z1), at(x1, y0, z0), at(x1, y1, z0), at(x1, y1, z1), side) }
        if whole || p[0] > -1 { put(edge, edgeGain, at(x0, y0, z0), at(x0, y0, z1), at(x0, y1, z1), at(x0, y1, z0), side) }
        let flat = look.hasPrefix("#") ? look : "#0b0a10", flatGain = look.hasPrefix("#") ? gain : 1
        if whole { put(look, gain, at(x1, y0, z0), at(x0, y0, z0), at(x0, y1, z0), at(x1, y1, z0), front) }
        if y1 < 6 { put(flat, flatGain, at(x0, y1, z1), at(x1, y1, z1), at(x1, y1, z0), at(x0, y1, z0), [1, 1]) }
        if y0 > 1 { put(flat, flatGain, at(x0, y0, z0), at(x1, y0, z0), at(x1, y0, z1), at(x0, y0, z1), [1, 1]) }
    }

    private static func halo(_ item: Street.Item, into part: inout Part) {
        guard let r = item.r, let tone = item.c, let p = item.p, p.count == 3 else { return }
        card(&part, p[0], p[1], p[2], r, tone, item.a ?? 0.8)
    }

    private static func card(_ part: inout Part, _ x: Double, _ y: Double, _ z: Double, _ r: Double, _ tone: String, _ solid: Double) {
        quad(&part, SCNVector3(x - r, y - r, z), SCNVector3(x + r, y - r, z), SCNVector3(x + r, y + r, z), SCNVector3(x - r, y + r, z), u: 1, v: 1, from: [0, 0], color: light(tone, 1) + [Float(solid)])
    }

    // Corners as they come: x y z, the place in the picture, the light there and how solid it is.
    private static func mesh(_ item: Street.Item, solid: inout [String: Part], clear: inout [String: Part]) {
        guard let list = item.tris, let look = item.t, list.count >= 27 else { return }
        var part = Part()
        for i in stride(from: 0, to: list.count - list.count % 27, by: 9) {
            part.points.append(SCNVector3(list[i], list[i + 1], list[i + 2]))
            part.places.append(CGPoint(x: CGFloat(list[i + 3]), y: CGFloat(list[i + 4])))
            part.colors += [list[i + 5], list[i + 6], list[i + 7], 1]
        }
        // Loose corners become the four-cornered pieces the rest is made of by repeating the last one.
        var whole = Part()
        for i in stride(from: 0, to: part.points.count, by: 3) {
            for k in [0, 1, 2, 2] {
                whole.points.append(part.points[i + k]); whole.places.append(part.places[i + k])
                whole.colors += part.colors[(i + k) * 4..<(i + k) * 4 + 4]
            }
        }
        let thin = list[8]
        if look == "flame" || thin < 1 { let key = look == "flame" ? look : "\(look)*1*\(thin)", old = clear[key] ?? Part(); clear[key] = Part(points: old.points + whole.points, places: old.places + whole.places, colors: old.colors + whole.colors) }
        else { let old = solid[look] ?? Part(); solid[look] = Part(points: old.points + whole.points, places: old.places + whole.places, colors: old.colors + whole.colors) }
    }

    private static func shape(_ parts: [Part], lit: Bool = false) -> SCNGeometry? {
        var points: [SCNVector3] = [], places: [CGPoint] = [], colors: [Float] = [], elements: [SCNGeometryElement] = []
        for part in parts {
            let start = Int32(points.count)
            points += part.points; places += part.places; colors += part.colors
            var order: [Int32] = []
            for i in stride(from: start, to: start + Int32(part.points.count), by: 4) { order += [i, i + 1, i + 2, i, i + 2, i + 3] }
            elements.append(SCNGeometryElement(indices: order, primitiveType: .triangles))
        }
        guard !points.isEmpty else { return nil }
        var sources = [SCNGeometrySource(vertices: points), SCNGeometrySource(textureCoordinates: places), tint(colors, points.count)]
        if lit {
            var normals: [SCNVector3] = []
            for i in stride(from: 0, to: points.count, by: 4) {
                let a = points[i], b = points[i + 1], c = points[i + 2]
                let u = (b.x - a.x, b.y - a.y, b.z - a.z), v = (c.x - a.x, c.y - a.y, c.z - a.z)
                let n = (u.1 * v.2 - u.2 * v.1, u.2 * v.0 - u.0 * v.2, u.0 * v.1 - u.1 * v.0), long = max(1e-9, (n.0 * n.0 + n.1 * n.1 + n.2 * n.2).squareRoot())
                for _ in 0..<4 { normals.append(SCNVector3(n.0 / long, n.1 / long, n.2 / long)) }
            }
            sources.append(SCNGeometrySource(normals: normals))
        }
        return SCNGeometry(sources: sources, elements: elements)
    }

    private static func tint(_ colors: [Float], _ count: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: colors.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .color, vectorCount: count, usesFloatComponents: true,
                          componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
    }
}
