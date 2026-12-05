import AppKit
import QuartzCore
import SwiftUI

// Background layers are driven by Core Animation so the render server does the
// work; the SwiftUI tree never re-evaluates per frame.

private func ice(_ rgb: (CGFloat, CGFloat, CGFloat), _ alpha: CGFloat) -> CGColor {
    CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
}
private let iceBlue = (CGFloat(0.678), CGFloat(0.871), CGFloat(0.976))
private let glacier = (CGFloat(0.361), CGFloat(0.612), CGFloat(0.831))

final class AuroraView: NSView {
    private let base = CAGradientLayer()
    private let sheets: [CAGradientLayer] = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private let snowHolder = CALayer()
    private let veil = CAGradientLayer()
    private var flakes: [CALayer] = []
    private var shards: [CAShapeLayer] = []
    private var snowRandom = SystemRandomNumberGenerator()
    private var animate = true
    private let sidebar: Bool

    init(sidebar: Bool = false) {
        self.sidebar = sidebar
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        guard let root = layer else { return }
        if sidebar {
            root.addSublayer(snowHolder)
            buildSnow()
            return
        }
        root.addSublayer(base)
        root.addSublayer(snowHolder)
        root.addSublayer(veil)
        base.startPoint = CGPoint(x: 0, y: 0); base.endPoint = CGPoint(x: 0.7, y: 1)
        for (index, sheet) in sheets.enumerated() {
            sheet.type = .radial
            sheet.startPoint = CGPoint(x: 0.5, y: 0.5)
            sheet.endPoint = CGPoint(x: 1, y: 1)
            let tint = index == 1 ? iceBlue : glacier
            let alpha: CGFloat = [0.13, 0.085, 0.065][index]
            sheet.colors = [ice(tint, alpha), ice(tint, alpha * 0.55), ice(tint, alpha * 0.18), ice(tint, 0)]
            sheet.locations = [0, 0.35, 0.62, 1]
            sheet.compositingFilter = "plusLighter"
            root.addSublayer(sheet)
        }
        snowHolder.mask = veil
        veil.startPoint = CGPoint(x: 0.5, y: 0); veil.endPoint = CGPoint(x: 0.5, y: 1)
        veil.colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0.92), CGColor(gray: 1, alpha: 0.92), CGColor(gray: 1, alpha: 1)]
        veil.locations = [0, 0.22, 0.78, 1]
        buildSnow()
        buildShards()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var configuredSize:CGSize?,configuredAnimation:Bool?
    func setAnimated(_ on: Bool) { guard on != animate else{return};animate = on; needsLayout = true }

    override var isOpaque: Bool { !sidebar }
    override func hitTest(_ point: NSPoint) -> NSView? { sidebar ? nil : super.hitTest(point) }

    private func buildSnow() {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 11) % 100_000) / 100_000 }
        snowHolder.sublayers?.forEach { $0.removeFromSuperlayer() }
        flakes = []
        // Three depth layers: far flakes are small and dim, near ones larger, faster and softer.
        let layers: [(count: Int, size: ClosedRange<CGFloat>, alpha: CGFloat, speed: ClosedRange<Double>, blur: CGFloat)] = [
            (104, 1.1...2.0, 0.55, 1.6...3.2, 0),
            (72, 1.8...3.4, 0.75, 3...6, 0.8),
            (34, 3.0...6.0, 0.90, 5.5...10, 2.6)
        ]
        for (index, layer) in layers.enumerated() {
            let count = sidebar ? [16, 7, 0][index] : layer.count
            for _ in 0..<count {
                let dot = CALayer()
                let d = (layer.size.lowerBound + next() * (layer.size.upperBound - layer.size.lowerBound)) * (sidebar ? 0.90 : 1)
                dot.frame = CGRect(x: 0, y: 0, width: d, height: d)
                dot.cornerRadius = d / 2
                dot.backgroundColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: layer.alpha * (sidebar ? 0.62 : 1))
                if !sidebar && layer.blur > 0 {
                    dot.shadowColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.8)
                    dot.shadowPath = CGPath(ellipseIn:dot.bounds,transform:nil)
                    dot.shadowRadius = layer.blur
                    dot.shadowOpacity = 1
                    dot.shadowOffset = .zero
                }
                dot.setValue(layer.speed.lowerBound + next() * (layer.speed.upperBound - layer.speed.lowerBound), forKey: "speed")
                dot.setValue(layer.alpha, forKey: "baseAlpha")
                snowHolder.addSublayer(dot)
                flakes.append(dot)
            }
        }
    }

    /// Slow drifting ice needles; they live above the snow mask so they cross the whole window.
    private func buildShards() {
        var seed: UInt64 = 0x2545F4914F6CDD1D
        func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 12) % 10_000) / 10_000 }
        shards = (0..<20).map { index in
            let length = 26 + next() * 46
            let shard = CAShapeLayer()
            shard.bounds = CGRect(x: 0, y: 0, width: length, height: length)
            shard.path = Self.needle(length)
            shard.strokeColor = ice(iceBlue, 0.85)
            shard.fillColor = nil
            shard.lineWidth = 0.7
            shard.lineCap = .round
            shard.opacity = 0
            shard.setValue(index, forKey: "index")
            layer?.insertSublayer(shard, above: snowHolder)
            return shard
        }
    }

    private static func needle(_ length: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let mid = length / 2, span = length * 0.46
        path.move(to: CGPoint(x: mid, y: mid + span))
        path.addLine(to: CGPoint(x: mid, y: mid - span))
        for step in stride(from: -0.6, through: 0.6, by: 0.3) {
            let y = mid + span * CGFloat(step)
            let arm = span * 0.42 * (1 - abs(CGFloat(step)))
            path.move(to: CGPoint(x: mid, y: y))
            path.addLine(to: CGPoint(x: mid + arm, y: y - arm * 0.85))
            path.move(to: CGPoint(x: mid, y: y))
            path.addLine(to: CGPoint(x: mid - arm, y: y - arm * 0.85))
        }
        return path
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let b = bounds
        guard b.size != configuredSize || animate != configuredAnimation else{CATransaction.commit();return};configuredSize=b.size;configuredAnimation=animate
        if sidebar {
            snowHolder.frame = b
            for dot in flakes {
                dot.removeAllAnimations()
                guard animate, b.width > 0, b.height > 0 else { continue }
                let top = b.height + dot.bounds.height + 12, bottom = -dot.bounds.height - 12
                let drift = (top - bottom) * 0.24
                let x = CGFloat.random(in: 0...(b.width + drift), using: &snowRandom)
                let travel = CABasicAnimation(keyPath: "position")
                travel.fromValue = NSValue(point: CGPoint(x: x, y: top))
                travel.toValue = NSValue(point: CGPoint(x: x - drift, y: bottom))
                travel.duration = fallDuration(dot, height: b.height)
                travel.beginTime = CACurrentMediaTime() - Double.random(in: 0..<travel.duration, using: &snowRandom)
                travel.repeatCount = .infinity
                travel.timingFunction = CAMediaTimingFunction(name: .linear)
                dot.add(travel, forKey: "fall")
            }
            CATransaction.commit()
            return
        }
        if !animate{for item in sheets{item.removeAllAnimations()};for dot in flakes{dot.removeAllAnimations()}}
        base.frame = b
        base.colors = [ice((0.012, 0.018, 0.028), 1), ice((0.026, 0.037, 0.054), 1), ice((0.010, 0.015, 0.024), 1)]
        base.locations = [0, 0.45, 1]
        snowHolder.frame = b
        veil.frame = b
        let sizes: [CGFloat] = [1.05, 0.82, 0.90]
        let anchors: [(CGFloat, CGFloat)] = [(0.24, 0.22), (0.82, 0.14), (0.60, 0.96)]
        for (index, sheet) in sheets.enumerated() {
            let diameter = b.width * sizes[index]
            sheet.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            sheet.position = CGPoint(x: b.width * anchors[index].0, y: b.height * anchors[index].1)
            if animate {
                let drift = CABasicAnimation(keyPath: "position")
                drift.fromValue = NSValue(point: sheet.position)
                drift.toValue = NSValue(point: CGPoint(x: sheet.position.x + (index == 1 ? -1 : 1) * b.width * 0.06,
                                                       y: sheet.position.y + (index == 2 ? -1 : 1) * b.height * 0.05))
                drift.duration = 20 + Double(index) * 5
                drift.autoreverses = true
                drift.repeatCount = .infinity
                drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                sheet.add(drift, forKey: "drift")
            }
        }
        if animate {
            for dot in flakes {
                let baseAlpha = (dot.value(forKey: "baseAlpha") as? CGFloat) ?? 0.5
                let x = CGFloat.random(in: 0...max(1, b.width), using: &snowRandom)
                let size = dot.frame.width
                // Layer coordinates run bottom-up here, so start above the top edge and fall past the bottom.
                let travel = CABasicAnimation(keyPath: "position.y")
                travel.fromValue = b.height + size + 12
                travel.toValue = -size - 12
                travel.duration = fallDuration(dot, height: b.height)
                travel.beginTime = CACurrentMediaTime() - Double.random(in: 0..<travel.duration, using: &snowRandom)
                travel.repeatCount = .infinity
                travel.timingFunction = CAMediaTimingFunction(name: .linear)
                dot.add(travel, forKey: "fall")
                dot.position.x = x
                let sway = CAKeyframeAnimation(keyPath: "position.x")
                let amplitude = 3 + CGFloat.random(in: 0...8, using: &snowRandom)
                sway.values = [x - amplitude, x + amplitude * 0.6, x - amplitude * 0.4, x + amplitude].map { $0 }
                sway.duration = Double.random(in: 9...18, using: &snowRandom)
                sway.beginTime = CACurrentMediaTime() - Double.random(in: 0..<sway.duration, using: &snowRandom)
                sway.repeatCount = .infinity
                sway.autoreverses = true
                sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                dot.add(sway, forKey: "sway")
                if Bool.random(using: &snowRandom) {
                    let twinkle = CABasicAnimation(keyPath: "opacity")
                    twinkle.fromValue = baseAlpha * 0.55
                    twinkle.toValue = baseAlpha
                    twinkle.duration = Double.random(in: 2.4...5.5, using: &snowRandom)
                    twinkle.beginTime = CACurrentMediaTime() - Double.random(in: 0..<3, using: &snowRandom)
                    twinkle.autoreverses = true
                    twinkle.repeatCount = .infinity
                    dot.add(twinkle, forKey: "twinkle")
                }
            }
        }
        CATransaction.commit()
    }

    private func fallDuration(_ dot: CALayer, height: CGFloat) -> Double {
        let speed = (dot.value(forKey: "speed") as? Double) ?? 12
        return Double(height + 40) / max(4, speed)
    }
}

struct AuroraLayer: NSViewRepresentable {
    var animated: Bool
    var sidebar = false
    func makeNSView(context: Context) -> AuroraView { let v = AuroraView(sidebar: sidebar); v.setAnimated(animated); return v }
    func updateNSView(_ view: AuroraView, context: Context) { view.setAnimated(animated) }
}

final class SheenView: NSView {
    private let band = CAGradientLayer()
    private var duration: Double = 9
    private var animate = true
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.colors = [CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 0.42), CGColor(gray: 1, alpha: 0)]
        band.locations = [0, 0.5, 1]
        layer?.addSublayer(band)
    }
    required init?(coder: NSCoder) { fatalError() }
    func configure(duration: Double, animated: Bool) { guard self.duration != duration || animate != animated else{return}; self.duration = duration; animate = animated; needsLayout = true }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w = bounds.width, bandWidth = max(1, w * 0.45)
        band.frame = CGRect(x: 0, y: 0, width: bandWidth, height: bounds.height)
        band.removeAnimation(forKey: "sweep")
        if animate {
            let sweep = CABasicAnimation(keyPath: "position.x")
            sweep.fromValue = -bandWidth / 2
            sweep.toValue = w + bandWidth / 2
            sweep.duration = duration
            sweep.repeatCount = .infinity
            sweep.timingFunction = CAMediaTimingFunction(name: .linear)
            band.add(sweep, forKey: "sweep")
        }
        CATransaction.commit()
    }
}

struct SheenLayer: NSViewRepresentable {
    var duration: Double
    var animated: Bool
    func makeNSView(context: Context) -> SheenView { let v = SheenView(); v.configure(duration: duration, animated: animated); return v }
    func updateNSView(_ view: SheenView, context: Context) { view.configure(duration: duration, animated: animated) }
}
