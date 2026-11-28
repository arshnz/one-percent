import SwiftUI

// The launch splash: the app icon's rocket, flames lit, hovering for a beat,
// then launching off the top-right corner while the app fades in beneath.
// About a second and a half; a tap skips it. With Reduce Motion on, the
// rocket just glows and fades — no shake, no launch, no sparks.
//
// Everything is drawn in the icon's own 24-point grid (the rocket is the same
// line drawing as AppIcon), so it matches the icon exactly at any size.
struct SplashView: View {
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var finished = false

    /// The icon's background.
    static let background = Color(red: 0x1B / 255, green: 0x1A / 255, blue: 0x17 / 255)

    // Timeline, in seconds.
    private static let ignite = 0.12, hoverFrom = 0.3, launchAt = 0.95, launchFor = 0.6, doneAt = 1.45

    /// Debug builds: `-splashAt 0.6` freezes the splash at that moment, for
    /// checking frames by eye.
    private static let frozenAt: Double? = {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-splashAt"), i + 1 < a.count { return Double(a[i + 1]) }
        #endif
        return nil
    }()

    var body: some View {
        TimelineView(.animation) { tl in
            let t = Self.frozenAt ?? tl.date.timeIntervalSince(start)
            Canvas { ctx, size in draw(&ctx, size: size, t: t) } symbols: {
                Text("One Percent").font(.system(size: 22, weight: .medium, design: .serif))
                    .foregroundStyle(.white).tag("wordmark")
            }
        }
        .background(Self.background)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: finish)
        .task {
            if Self.frozenAt != nil { return }
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.9 : Self.doneAt))
            finish()
        }
        .accessibilityElement()
        .accessibilityLabel("One Percent")
        .accessibilityAddTraits(.isImage)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onDone()
    }

    // MARK: Geometry (icon grid units)

    /// Roughly the middle of the drawing, fins included.
    private static let centre = CGPoint(x: 13, y: 11)
    /// Where the exhaust leaves the body, between the two fins.
    private static let nozzle = CGPoint(x: 10.2, y: 13.8)
    /// Exhaust direction: down-left, straight back along the rocket's axis.
    private static let back = CGVector(dx: -0.7071, dy: 0.7071)

    private static func ease(_ x: Double) -> Double { max(0, min(1, x)) }

    /// Where the rocket sits, in points from the screen centre.
    private func offset(_ t: Double, size: CGSize) -> CGSize {
        guard !reduceMotion else { return .zero }
        var dx = 0.0, dy = 0.0
        if t > Self.hoverFrom && t < Self.launchAt + 0.1 {
            // A light tremble while the engines build.
            dx = 0.9 * sin(t * 57)
            dy = 0.9 * sin(t * 43 + 1.1)
        }
        if t > Self.launchAt {
            let p = Self.ease((t - Self.launchAt) / Self.launchFor)
            let d = pow(p, 2.1) * Double(max(size.width, size.height)) * 1.05
            dx += d * 0.7071
            dy -= d * 0.7071
        }
        return CGSize(width: dx, height: dy)
    }

    private func scale(_ size: CGSize) -> CGFloat { min(size.width, size.height) * 0.34 / 24 }

    // MARK: Drawing

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let s = scale(size)
        let mid = CGPoint(x: size.width / 2, y: size.height / 2 - size.height * 0.04)
        let off = offset(t, size: size)
        let appear = Self.ease(t / 0.3)

        if !reduceMotion { drawSparks(&ctx, size: size, s: s, mid: mid, t: t) }

        var rocket = ctx
        rocket.opacity = appear
        rocket.translateBy(x: mid.x + off.width, y: mid.y + off.height)
        let grow = 0.92 + 0.08 * appear
        rocket.scaleBy(x: s * grow, y: s * grow)
        rocket.translateBy(x: -Self.centre.x, y: -Self.centre.y)

        drawFlames(&rocket, t: t)
        drawRocket(&rocket)

        // The wordmark settles in under the rocket, and leaves before it does.
        let word = Self.ease((t - 0.25) / 0.3) * (1 - Self.ease((t - (reduceMotion ? 0.6 : 1.0)) / 0.25))
        if word > 0, let mark = ctx.resolveSymbol(id: "wordmark") {
            var w = ctx
            w.opacity = word * 0.85
            w.draw(mark, at: CGPoint(x: size.width / 2, y: mid.y + 24 * s * 0.62 + 8 * (1 - word)))
        }
    }

    /// The icon's rocket: body, two fins and the porthole-less nose, as lines.
    private func drawRocket(_ ctx: inout GraphicsContext) {
        var body = Path()
        body.move(to: CGPoint(x: 12, y: 15))
        body.addLine(to: CGPoint(x: 9, y: 12))
        body.addQuadCurve(to: CGPoint(x: 11, y: 8.05), control: CGPoint(x: 9.85, y: 9.9))
        body.addCurve(to: CGPoint(x: 22, y: 2), control1: CGPoint(x: 13.6, y: 4.3), control2: CGPoint(x: 18.2, y: 2))
        body.addCurve(to: CGPoint(x: 16, y: 13), control1: CGPoint(x: 22, y: 4.72), control2: CGPoint(x: 21.22, y: 9.5))
        body.addQuadCurve(to: CGPoint(x: 12, y: 15), control: CGPoint(x: 14.15, y: 14.2))
        body.closeSubpath()

        var leftFin = Path()
        leftFin.move(to: CGPoint(x: 9, y: 12))
        leftFin.addLine(to: CGPoint(x: 4, y: 12))
        leftFin.addCurve(to: CGPoint(x: 6, y: 8), control1: CGPoint(x: 4, y: 12), control2: CGPoint(x: 4.55, y: 8.97))
        leftFin.addCurve(to: CGPoint(x: 11, y: 8), control1: CGPoint(x: 7.62, y: 6.92), control2: CGPoint(x: 11, y: 8))

        var lowerFin = Path()
        lowerFin.move(to: CGPoint(x: 12, y: 15))
        lowerFin.addLine(to: CGPoint(x: 12, y: 20))
        lowerFin.addCurve(to: CGPoint(x: 16, y: 18), control1: CGPoint(x: 12, y: 20), control2: CGPoint(x: 15.03, y: 19.45))
        lowerFin.addCurve(to: CGPoint(x: 16, y: 13), control1: CGPoint(x: 17.08, y: 16.38), control2: CGPoint(x: 16, y: 13))

        // Fill first so the flames never show through the hull.
        for p in [leftFin, lowerFin, body] { ctx.fill(p, with: .color(Self.background)) }
        let line = StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)
        for p in [leftFin, lowerFin, body] { ctx.stroke(p, with: .color(.white), style: line) }
    }

    /// Three flickering teardrops and a soft glow, pointing back along the axis.
    private func drawFlames(_ ctx: inout GraphicsContext, t: Double) {
        let lit = Self.ease((t - Self.ignite) / 0.25)
        guard lit > 0 else { return }
        let launching = reduceMotion ? 0 : Self.ease((t - Self.launchAt) / 0.35)
        let flicker = reduceMotion ? 1 : 1 + 0.13 * sin(t * 39) + 0.07 * sin(t * 23 + 1.3) + 0.05 * sin(t * 71 + 0.4)
        let length = 5.6 * lit * flicker * (1 + 0.6 * launching)
        let width = 4.6 * (0.6 + 0.4 * lit) * (reduceMotion ? 1 : 1 + 0.06 * sin(t * 31 + 2))

        var f = ctx
        f.translateBy(x: Self.nozzle.x, y: Self.nozzle.y)
        f.rotate(by: .radians(atan2(Self.back.dy, Self.back.dx)))

        var glow = f
        glow.addFilter(.blur(radius: 1.6))
        glow.opacity = 0.55
        glow.fill(Self.flame(length: length * 1.15, width: width * 1.5), with: .color(Color(red: 0.91, green: 0.45, blue: 0.23)))

        f.fill(Self.flame(length: length, width: width), with: .color(Color(red: 0.88, green: 0.43, blue: 0.24)))
        f.fill(Self.flame(length: length * 0.68, width: width * 0.68), with: .color(Color(red: 0.95, green: 0.71, blue: 0.31)))
        f.fill(Self.flame(length: length * 0.36, width: width * 0.4), with: .color(Color(red: 1, green: 0.95, blue: 0.80)))
    }

    /// A teardrop along +x: rounded at the nozzle, tapering to a point.
    private static func flame(length: Double, width: Double) -> Path {
        var p = Path()
        let h = width / 2
        p.move(to: CGPoint(x: 0, y: -h))
        p.addCurve(to: CGPoint(x: length, y: 0), control1: CGPoint(x: length * 0.45, y: -h * 1.05), control2: CGPoint(x: length * 0.8, y: -h * 0.45))
        p.addCurve(to: CGPoint(x: 0, y: h), control1: CGPoint(x: length * 0.8, y: h * 0.45), control2: CGPoint(x: length * 0.45, y: h * 1.05))
        p.addQuadCurve(to: CGPoint(x: 0, y: -h), control: CGPoint(x: -h * 1.1, y: 0))
        return p
    }

    /// Embers shed from the nozzle, left behind as the rocket moves.
    private func drawSparks(_ ctx: inout GraphicsContext, size: CGSize, s: CGFloat, mid: CGPoint, t: Double) {
        let life = 0.5, every = 0.028
        let first = Self.hoverFrom, last = Self.launchAt + Self.launchFor
        let n = Int((last - first) / every)
        let nozzle = CGVector(dx: (Self.nozzle.x - Self.centre.x) * s, dy: (Self.nozzle.y - Self.centre.y) * s)
        for i in 0..<n {
            let born = first + Double(i) * every
            let age = t - born
            guard age > 0, age < life else { continue }
            // Cheap per-spark randomness that's stable from frame to frame.
            let r1 = Self.hash(i, 1), r2 = Self.hash(i, 2), r3 = Self.hash(i, 3)
            let o = offset(born, size: size)
            let speed = 90 + 110 * r1
            let spread = (r2 - 0.5) * 70
            let x = mid.x + o.width + nozzle.dx + (Self.back.dx * speed - Self.back.dy * spread) * age
            let y = mid.y + o.height + nozzle.dy + (Self.back.dy * speed + Self.back.dx * spread) * age
            let fade = 1 - age / life
            let r = (1.2 + 2.2 * r3) * fade
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                     with: .color(Color(red: 0.96, green: 0.62 + 0.25 * r3, blue: 0.30).opacity(0.85 * fade)))
        }
    }

    private static func hash(_ i: Int, _ salt: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return x - floor(x)
    }
}

#Preview { SplashView {} }
