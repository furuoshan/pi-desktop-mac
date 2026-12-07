import SwiftUI

/// Frost overlay rendered from Artwork/Frost by Tools/FrostCorner.swift.
/// Falls back to the drawn corner when the asset is not bundled.
struct FrostCornerArt: View {
    static let image: NSImage? = {
        let roots = [Bundle.main.resourceURL, Bundle.main.bundleURL.appendingPathComponent("Contents/Resources")].compactMap { $0 }
        let names = ["Frost/FrostCorner@2x", "Frost/FrostCorner", "FrostCorner@2x", "FrostCorner"]
        for root in roots {
            for name in names {
                let url = root.appendingPathComponent(name + ".png")
                if FileManager.default.fileExists(atPath: url.path), let image = NSImage(contentsOf: url) { return image }
            }
        }
        return nil
    }()

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
        } else {
            CrystalCorner()
        }
    }
}

struct FrostSelectionMark: View {
    let active: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(active ? Tone.ice : Color.white.opacity(0.14))
            .frame(width: 2, height: 14)
            .shadow(color: active ? Tone.ice.opacity(0.55) : .clear, radius: 4)
            .accessibilityHidden(true)
    }
}

extension View {
    func frostSelectionBackground(_ active: Bool) -> some View {
        background {
            if active {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LinearGradient(colors: [Tone.ice.opacity(0.11), Tone.ice.opacity(0.02)],
                                         startPoint: .leading, endPoint: .trailing))
            }
        }
    }
}

struct GenerationSnowflake: View {
    let active: Bool
    let projectTrust: ProjectTrustStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var status: String { active ? "正在生成" : projectTrust.label }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active || reduceMotion)) { timeline in
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 3
                func point(from origin: CGPoint, angle: Double, distance: CGFloat) -> CGPoint {
                    CGPoint(x: origin.x + cos(angle) * distance, y: origin.y + sin(angle) * distance)
                }

                var crystal = Path()
                for arm in 0..<6 {
                    let angle = Double(arm) * .pi / 3 - .pi / 2
                    crystal.move(to: center)
                    crystal.addLine(to: point(from: center, angle: angle, distance: radius))
                    let joint = point(from: center, angle: angle, distance: radius * 0.62)
                    for side in [-1.0, 1.0] {
                        crystal.move(to: joint)
                        crystal.addLine(to: point(from: joint, angle: angle + side * .pi / 3, distance: radius * 0.32))
                    }
                }
                let line = StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
                if !active, projectTrust.isTrusted {
                    var glow = context
                    glow.addFilter(.blur(radius: 2))
                    glow.stroke(crystal, with: .color(Tone.ice.opacity(0.7)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    context.stroke(crystal, with: .color(Tone.ice), style: line)
                } else {
                    context.stroke(crystal, with: .color(Tone.ice.opacity(active ? 0.8 : 0.5)), style: line)
                }
                guard active, !reduceMotion else { return }

                let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.15) / 1.15
                let bandWidth: CGFloat = 7
                let front = CGFloat(phase) * (radius + bandWidth + 1)
                let start = max(0, front - bandWidth)
                let peak = max(0, front - bandWidth * 0.36)
                let stop = max(front, 0.01)
                let gradient = Gradient(stops: [
                    .init(color: Tone.glacier.opacity(front < bandWidth * 0.36 ? 0.7 : 0), location: 0),
                    .init(color: .white, location: (peak - start) / (stop - start)),
                    .init(color: .white.opacity(0), location: 1)
                ])
                let light = GraphicsContext.Shading.radialGradient(gradient, center: center, startRadius: start, endRadius: stop)
                var glow = context
                glow.addFilter(.blur(radius: 1.4))
                glow.stroke(crystal, with: light, style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
                context.stroke(crystal, with: light, style: line)
            }
        }
        .frame(width: 21, height: 21)
        .help(status)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("状态")
        .accessibilityValue(status)
    }
}

/// The same snowflake pulses for generation and stays steady for unread replies.
struct SidebarSnowflake: View {
    let pulsing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var icon: some View {
        Image(systemName: "snowflake")
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Tone.ice)
            .shadow(color: Tone.ice.opacity(0.7), radius: 3)
            .fixedSize()
    }

    var body: some View {
        Group {
            if pulsing && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                    icon.opacity(0.30 + 0.70 * (1 + cos(2 * .pi * phase)) / 2)
                }
            } else {
                icon
            }
        }
        .accessibilityHidden(true)
    }
}

/// Irregular white snow ridge sitting on the top edge of the composer.
struct SnowCap: View {
    var body: some View {
        Canvas { ctx, size in
            var seed: UInt64 = 0xA24BAED4963EE407
            func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double((seed >> 11) % 10_000) / 10_000 }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            var x = 0.0
            while x < size.width {
                x = min(size.width, x + 3 + next() * 7)
                let h = 1.5 + next() * max(1, size.height - 2.5)
                path.addLine(to: CGPoint(x: x, y: size.height - h))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            ctx.fill(path, with: .linearGradient(
                Gradient(colors: [.white.opacity(0), .white.opacity(0.85), .white.opacity(0.95), .white.opacity(0.85), .white.opacity(0)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Frost crystals radiating inward from the composer or sidebar corner.
struct CrystalCorner: View {
    var sidebar = false
    var body: some View {
        Canvas { ctx, size in
            var seed: UInt64 = 0x2545F4914F6CDD1D
            func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double((seed >> 12) % 10_000) / 10_000 }
            if sidebar {
                sidebarFrost(ctx, size, next)
                return
            }
            let origin = CGPoint(x: size.width, y: size.height)
            for i in 0..<20 {
                let angle = Double.pi + Double(i) / 19 * (Double.pi / 2) + (next() - 0.5) * 0.10
                let length = size.width * (0.10 + pow(next(), 2) * 0.42)
                let tip = CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
                var line = Path()
                line.move(to: origin)
                line.addLine(to: tip)
                ctx.stroke(line, with: .linearGradient(Gradient(colors: [.white.opacity(0.22), .white.opacity(0)]), startPoint: origin, endPoint: tip), lineWidth: 0.5)
                if next() > 0.45 {
                    let mid = CGPoint(x: origin.x + cos(angle) * length * 0.55, y: origin.y + sin(angle) * length * 0.55)
                    for side in [-1.0, 1.0] {
                        var twig = Path()
                        twig.move(to: mid)
                        twig.addLine(to: CGPoint(x: mid.x + cos(angle + side * 0.7) * length * 0.14, y: mid.y + sin(angle + side * 0.7) * length * 0.14))
                        ctx.stroke(twig, with: .color(.white.opacity(0.18)), lineWidth: 0.5)
                    }
                }
            }
            for _ in 0..<110 {
                let r = next() * 0.9
                let a = Double.pi + next() * (Double.pi / 2)
                let p = CGPoint(x: origin.x + cos(a) * size.width * r, y: origin.y + sin(a) * size.width * r)
                let d = 0.6 + next() * 1.1
                ctx.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: d, height: d)), with: .color(.white.opacity(0.10 + 0.35 * (1 - r))))
            }
        }
        .mask(LinearGradient(colors: [.clear, .white], startPoint: sidebar ? .topTrailing : .leading, endPoint: sidebar ? .bottomLeading : .trailing))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func sidebarFrost(_ ctx: GraphicsContext, _ size: CGSize, _ next: () -> Double) {
        let origin = CGPoint(x: -2, y: size.height + 2)
        let haze = Gradient(stops: [.init(color: Tone.glacier.opacity(0.30), location: 0),
                                    .init(color: Tone.ice.opacity(0.13), location: 0.36),
                                    .init(color: .clear, location: 1)])
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(haze, center: origin, startRadius: 0, endRadius: min(size.width, size.height) * 0.84))
        func offset(_ base: CGPoint, _ angle: Double, _ reach: Double) -> CGPoint {
            CGPoint(x: base.x + cos(angle) * size.width * reach, y: base.y - sin(angle) * size.height * reach)
        }
        func stroke(_ start: CGPoint, _ end: CGPoint, _ strength: Double, _ width: CGFloat) {
            var line = Path(); line.move(to: start); line.addLine(to: end)
            ctx.stroke(line, with: .linearGradient(Gradient(colors: [Tone.ice.opacity(strength), .clear]), startPoint: start, endPoint: end), lineWidth: width)
        }
        for i in 0..<23 {
            let angle = 0.04 + Double(i) / 22 * 1.49 + (next() - 0.5) * 0.10
            let reach = 0.39 + 0.63 * pow(next(), 0.72)
            stroke(origin, offset(origin, angle, reach), 0.24 + next() * 0.20, i.isMultiple(of: 4) ? 1 : 0.55)
            for step in stride(from: 0.18, through: 0.88, by: 0.13) {
                let base = offset(origin, angle, reach * step)
                for sign in [-1.0, 1.0] where next() > 0.20 {
                    let branch = angle + sign * (0.52 + 0.19 * next())
                    let arm = reach * (0.09 + 0.14 * next()) * (1 - step * 0.64)
                    stroke(base, offset(base, branch, arm), 0.29 * (1 - step * 0.60), 0.55)
                    if i.isMultiple(of: 3) {
                        let twig = offset(base, branch, arm * 0.48)
                        stroke(twig, offset(twig, branch - sign * 0.60, arm * 0.36), 0.17, 0.45)
                    }
                }
            }
        }
        for _ in 0..<240 {
            let reach = pow(next(), 1.6), point = offset(origin, next() * .pi / 2, reach)
            let diameter = 0.55 + next() * 1.25
            ctx.fill(Path(ellipseIn: CGRect(x: point.x, y: point.y, width: diameter, height: diameter)), with: .color(Tone.ice.opacity(0.30 * (1 - reach))))
        }
    }
}
