// Renders the frost overlay used by the desktop pickers.
// An impact fracture: primary cracks radiate from one point, secondary cracks fork
// off them at irregular angles, and a few irregular rings tie the rays together.
// Usage: swift Tools/FrostCorner.swift Artwork/Frost
import AppKit
import CoreGraphics
import Foundation

let outputDirectory = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Artwork/Frost"
let width = 1200, height = 600
let space = CGColorSpace(name: CGColorSpace.sRGB)!

struct Random {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double((state >> 11) & 0xFFFF_FFFF) / Double(0xFFFF_FFFF)
    }
    mutating func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * next() }
}

func ice(_ alpha: Double, tint: Double = 0.0) -> CGColor {
    let red = 1.0 - 0.18 * tint, green = 1.0 - 0.08 * tint
    return CGColor(colorSpace: space, components: [red, green, 1, max(0, min(1, alpha))])!
}

let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.setAllowsAntialiasing(true)
var random = Random(state: 0x1CE_5EED_2A17)

// Impact point just inside the bottom-right corner.
// Impact sits just outside the visible corner, so cracks read as entering the pane.
let impact = CGPoint(x: Double(width) - 78, y: 64)
let reach = 1080.0
func distance(_ x: Double, _ y: Double) -> Double { hypot(x - impact.x, y - impact.y) }
func fade(_ x: Double, _ y: Double) -> Double { max(0, 1 - pow(distance(x, y) / reach, 0.8)) }

/// Fills one tapered crack segment. Real fractures are widest at the impact and pinch out.
func ribbon(_ a: CGPoint, _ b: CGPoint, from widthA: Double, to widthB: Double,
            alpha: Double, tint: Double, glow: Double = 2.6) {
    let length = hypot(b.x - a.x, b.y - a.y)
    guard length > 0.01, alpha > 0.002, widthA > 0.02 || widthB > 0.02 else { return }
    let nx = -(b.y - a.y) / length, ny = (b.x - a.x) / length
    func quad(_ scale: Double) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: a.x + nx * widthA * scale / 2, y: a.y + ny * widthA * scale / 2))
        path.addLine(to: CGPoint(x: b.x + nx * widthB * scale / 2, y: b.y + ny * widthB * scale / 2))
        path.addLine(to: CGPoint(x: b.x - nx * widthB * scale / 2, y: b.y - ny * widthB * scale / 2))
        path.addLine(to: CGPoint(x: a.x - nx * widthA * scale / 2, y: a.y - ny * widthA * scale / 2))
        path.closeSubpath()
        return path
    }
    context.addPath(quad(glow))
    context.setFillColor(ice(alpha * 0.16, tint: tint))
    context.fillPath()
    context.addPath(quad(1))
    context.setFillColor(ice(alpha, tint: tint))
    context.fillPath()
}

// Cold bloom under the fracture.
let bloom = CGGradient(colorsSpace: space, colors: [ice(0.20), ice(0.06), ice(0)] as CFArray, locations: [0, 0.4, 1])!
context.drawRadialGradient(bloom, startCenter: impact, startRadius: 0, endCenter: impact, endRadius: reach * 0.8, options: [])

// MARK: - Fracture growth

/// One irregular polyline. Each vertex is jittered so nothing looks drafted.
@discardableResult
func crack(from start: CGPoint, heading: Double, length: Double, width startWidth: Double,
           depth: Int, taper: Double, jitter: Double) -> (end: CGPoint, heading: Double, width: Double) {
    let segments = 2 + Int(random.next() * 4)
    var point = start
    var angle = heading
    var lineWidth = startWidth
    var travelled = 0.0
    for index in 0..<segments {
        let step = length / Double(segments) * random.between(0.55, 1.45)
        // Ice propagates almost straight, then kinks at a flaw.
        angle += random.next() < 0.32 ? random.between(-jitter * 2.4, jitter * 2.4)
                                      : random.between(-jitter * 0.35, jitter * 0.35)
        let next = CGPoint(x: point.x + cos(angle) * step, y: point.y + sin(angle) * step)
        let progress = min(1, (travelled + step) / max(length, 1))
        let endWidth = max(0.16, startWidth * (1 - progress * taper))
        let alpha = (0.16 + 0.74 * fade(next.x, next.y)) * (0.55 + 0.45 * (1 - progress))
        ribbon(point, next, from: lineWidth, to: endWidth, alpha: alpha, tint: 0.35, glow: startWidth > 1.4 ? 3.1 : 1.9)
        point = next
        lineWidth = endWidth
        travelled += step
    }
    return (point, angle, lineWidth)
}

/// Secondary cracks fork off a parent line in an irregular, non-repeating way.
func fork(along origin: CGPoint, heading: Double, width: Double, budget: Int) {
    guard budget > 0, width > 0.18 else { return }
    let count = 1 + Int(random.next() * 2)
    for _ in 0..<count {
        let side = random.next() < 0.5 ? 1.0 : -1.0
        let spread = side * random.between(0.28, 1.35)
        let length = random.between(26, 130) * (0.5 + 0.5 * width)
        let result = crack(from: origin, heading: heading + spread, length: length,
                           width: max(0.45, width * random.between(0.42, 0.75)),
                           depth: budget - 1, taper: random.between(0.5, 0.9),
                           jitter: random.between(0.18, 0.55))
        if random.next() < 0.55 {
            fork(along: CGPoint(x: (origin.x + result.end.x) / 2 + random.between(-3, 3),
                                y: (origin.y + result.end.y) / 2 + random.between(-3, 3)),
                 heading: result.heading, width: result.width, budget: budget - 1)
        }
    }
}

// MARK: - Primary rays

var rays: [(angle: Double, tip: CGPoint)] = []
let rayCount = 13
for index in 0..<rayCount {
    // Uneven spacing: an impact never splits evenly.
    let base = 1.36 + Double(index) / Double(rayCount - 1) * 1.76
    let angle = base + random.between(-0.11, 0.11)
    let length = reach * random.between(0.13, 0.33)
    var point = CGPoint(x: impact.x + cos(angle) * random.between(4, 12), y: impact.y + sin(angle) * random.between(4, 12))
    var heading = angle
    var lineWidth = random.between(2.4, 4.6)
    let steps = 4 + Int(random.next() * 4)
    for step in 0..<steps {
        let stepLength = length / Double(steps) * random.between(0.75, 1.45)
        heading += random.next() < 0.30 ? random.between(-0.34, 0.34) : random.between(-0.05, 0.05)
        let next = CGPoint(x: point.x + cos(heading) * stepLength, y: point.y + sin(heading) * stepLength)
        let progress = Double(step + 1) / Double(steps)
        let endWidth = max(0.3, lineWidth * (1 - progress * 0.78))
        let ramp = min(1, distance(next.x, next.y) / 55)
        let alpha = (0.22 + 0.66 * fade(next.x, next.y)) * (1 - progress * 0.78) * ramp
        ribbon(point, next, from: lineWidth, to: endWidth, alpha: alpha, tint: 0.3, glow: 3.4)
        // Irregular side branches, denser and coarser along the ray.
        if random.next() < 0.9 {
            fork(along: CGPoint(x: (point.x + next.x) / 2 + random.between(-4, 4),
                                y: (point.y + next.y) / 2 + random.between(-4, 4)),
                 heading: heading, width: endWidth, budget: 1)
        }
        point = next
        lineWidth = endWidth
    }
    rays.append((angle, point))
}

// MARK: - Impact star

for _ in 0..<18 {
    let angle = random.between(0, 2 * .pi)
    let length = random.between(18, 86)
    crack(from: CGPoint(x: impact.x + cos(angle) * random.between(2, 9), y: impact.y + sin(angle) * random.between(2, 9)),
          heading: angle, length: length, width: random.between(0.7, 1.8),
          depth: 1, taper: 0.85, jitter: 0.4)
}

// MARK: - Rings

// Impulse rings around the impact: thin, broken up, crossing the rays at small angles.
for index in 0..<4 {
    let radius = 70 + Double(index) * random.between(58, 96) + random.between(-14, 14)
    var angle = random.between(1.2, 2.1)
    let end = angle + random.between(1.1, 1.9)
    var point = CGPoint(x: impact.x + cos(angle) * radius, y: impact.y + sin(angle) * radius)
    while angle < end {
        let step = random.between(0.035, 0.10)
        angle += step
        let wobble = random.between(-9, 9)
        let r = radius + wobble
        let next = CGPoint(x: impact.x + cos(angle) * r, y: impact.y + sin(angle) * r)
        // Rings are thinner than the rays and fade with radius, as in real impact fractures.
        let strength = 0.55 * fade(next.x, next.y) * (1 - Double(index) * 0.16)
        if random.next() > 0.12 {
            ribbon(point, next, from: 1.5, to: 1.15, alpha: strength, tint: 0.5, glow: 1.7)
        }
        if random.next() < 0.34 {
            fork(along: next, heading: angle + .pi / 2, width: 0.6, budget: 1)
        }
        point = next
    }
}

// MARK: - Edge melt

context.setBlendMode(.destinationIn)
let radial = CGGradient(colorsSpace: space, colors: [ice(1), ice(0.95), ice(0.45), ice(0)] as CFArray, locations: [0, 0.42, 0.78, 1])!
context.drawRadialGradient(radial, startCenter: impact, startRadius: 0, endCenter: impact, endRadius: reach * 1.05, options: [])

func edgeFade(from start: CGPoint, to end: CGPoint, alphaAtStart: Double) {
    let gradient = CGGradient(colorsSpace: space, colors: [ice(alphaAtStart), ice(1)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: start, end: end, options: [])
}
edgeFade(from: CGPoint(x: 0, y: Double(height)), to: CGPoint(x: 0, y: Double(height) * 0.5), alphaAtStart: 0)
edgeFade(from: CGPoint(x: 0, y: 0), to: CGPoint(x: Double(width) * 0.46, y: 0), alphaAtStart: 0)
context.setBlendMode(.normal)

let image = context.makeImage()!
let representation = NSBitmapImageRep(cgImage: image)
try FileManager.default.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)
let png = representation.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: outputDirectory).appendingPathComponent("FrostCorner@2x.png"))
print("wrote \(outputDirectory)/FrostCorner@2x.png (\(width)x\(height))")
