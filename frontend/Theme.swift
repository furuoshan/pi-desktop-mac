import AppKit
import CoreText
import SwiftUI

// MARK: - Palette

enum Tone {
    static let abyss = Color(red: 0.024, green: 0.035, blue: 0.051)
    static let depth = Color(red: 0.043, green: 0.062, blue: 0.086)
    static let glass = Color(red: 0.086, green: 0.112, blue: 0.145)
    /// Dialog surface sampled from the reference: #1B1C22 with a cool cast.
    static let card = Color(red: 0.074, green: 0.076, blue: 0.094)
    /// Composer surfaces sampled from Antigravity: outer slot and inner field.
    static let slot = Color(red: 0.047, green: 0.048, blue: 0.060)
    static let input = Color(red: 0.080, green: 0.081, blue: 0.101)
    static let cardTop = Color(red: 0.128, green: 0.132, blue: 0.160)
    static let ice = Color(red: 0.678, green: 0.871, blue: 0.976)
    static let glacier = Color(red: 0.361, green: 0.612, blue: 0.831)
    static let text = Color(red: 0.933, green: 0.957, blue: 0.980)
    static let prose = Color(red: 0.66, green: 0.68, blue: 0.71)
    static let dim = Color(red: 0.596, green: 0.678, blue: 0.757)
    static let faint = Color(red: 0.463, green: 0.533, blue: 0.612)
    static let hair = LinearGradient(colors: [.clear, .white.opacity(0.14), .clear], startPoint: .leading, endPoint: .trailing)
    static let edge = LinearGradient(colors: [.white.opacity(0.22), Tone.ice.opacity(0.10), .white.opacity(0.045)], startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: - Typography

enum Type {
    private static func latin(_ weight: CGFloat) -> String {
        switch weight {
        case ..<350: return "Avenir-Light"
        case ..<450: return "Avenir-Book"
        case ..<600: return "Avenir-Medium"
        case ..<750: return "Avenir-Heavy"
        default: return "Avenir-Black"
        }
    }
    private static let cjkFallback = "NotoSansSC-Regular"
    // Use the locally installed GBK edition; do not redistribute the font in Pi.app.
    private static let cjk = NSFont(name: "FZBWKSK--GBK1-0", size: 14) != nil ? "FZBWKSK--GBK1-0" : cjkFallback
    private static let mono = "JetBrainsMono-Regular"
    private static let display = "InstrumentSerif-Regular"
    private static let wght = NSNumber(value: 0x77676874)
    private static var cache: [String: NSFont] = [:]

    static func load() {
        var seen = Set<String>()
        for root in roots {
            guard let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { continue }
            for file in files where ["ttf", "otf", "ttc"].contains(file.pathExtension.lowercased()) {
                guard seen.insert(file.lastPathComponent).inserted else { continue }
                var error: Unmanaged<CFError>?
                CTFontManagerRegisterFontsForURL(file as CFURL, .process, &error)
            }
        }
    }
    private static var roots: [URL] {
        [Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
         Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Fonts"),
         Bundle.main.bundleURL.appendingPathComponent("Fonts")].compactMap { $0 }
    }

    private static func face(_ name: String, _ size: CGFloat, _ weight: CGFloat, cascade: Bool) -> NSFont {
        let key = "\(name)-\(size)-\(weight)-\(cascade)"
        if let hit = cache[key] { return hit }
        guard let base = NSFont(name: name, size: size) else { return NSFont.systemFont(ofSize: size) }
        var attributes: [NSFontDescriptor.AttributeName: Any] = name == mono ? [.variation: [wght: NSNumber(value: weight)]] : [:]
        let fallback = NSFontDescriptor(name: cjkFallback, size: size).addingAttributes([.variation: [wght: NSNumber(value: weight)]])
        attributes[.cascadeList] = cascade ? [NSFontDescriptor(name: cjk, size: size), fallback] : [fallback]
        let face = NSFont(descriptor: base.fontDescriptor.addingAttributes(attributes), size: size) ?? base
        cache[key] = face
        return face
    }

    /// Latin UI text with a Simplified Chinese companion face.
    static func ui(_ size: CGFloat, _ weight: CGFloat = 400) -> Font { Font(face(latin(weight), size, weight, cascade: true)) }
    /// Mixed-language headings use Avenir for Latin and Bei Wei for Chinese.
    static func zh(_ size: CGFloat, _ weight: CGFloat = 400) -> Font { ui(size, weight) }
    static func mono(_ size: CGFloat, _ weight: CGFloat = 400) -> Font { Font(face(mono, size, weight, cascade: true)) }
    static func serif(_ size: CGFloat) -> Font { Font(face(display, size, 400, cascade: true)) }
    /// AppKit face for the native text view.
    static func uiFont(_ size: CGFloat, _ weight: CGFloat = 400) -> NSFont { face(latin(weight), size, weight, cascade: true) }
}

/// Text with `.tracking` on labels only; keeps long paragraphs at natural rhythm.
private struct Tracked: ViewModifier {
    let value: CGFloat
    func body(content: Content) -> some View { content.tracking(value) }
}
extension View {
    func tracked(_ value: CGFloat) -> some View { modifier(Tracked(value: value)) }
}

// MARK: - Backdrop

/// Slow aurora sheets; drawn as radial gradients so no blur pass is needed.
struct Aurora: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        AuroraLayer(animated: !reduce)
            .background(Tone.abyss)
            .overlay(RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .center, startRadius: 240, endRadius: 900).allowsHitTesting(false))
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// Static film grain; one pass, no animation cost.
struct FrostGrain: View {
    var body: some View {
        Canvas { ctx, size in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double((seed >> 11) % 100_000) / 100_000 }
            let count = Int(size.width * size.height / 900)
            for _ in 0..<count {
                let x = next() * size.width, y = next() * size.height, d = 0.6 + next() * 0.9
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: .color(.white.opacity(0.008 + next() * 0.020)))
            }
        }
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Frost crystals growing from a corner; static, drawn once.
struct Rime: View {
    var corner: UnitPoint = .topTrailing
    var scale: CGFloat = 1
    var body: some View {
        Canvas { ctx, size in
                let mirror = corner == .topTrailing || corner == .bottomTrailing
                let origin = CGPoint(x: mirror ? size.width : 0, y: corner == .topTrailing || corner == .topLeading ? 0 : size.height)
                let dirX: CGFloat = mirror ? -1 : 1
                let dirY: CGFloat = corner == .topLeading || corner == .topTrailing ? 1 : -1
                let reach = min(size.width, size.height) * 0.62 * scale
                var seed: UInt64 = 0x2545F4914F6CDD1D
                func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double((seed >> 12) % 10_000) / 10_000 }
                let breath = 1.0
                for i in 0..<7 {
                    let angle = Double(i) / 7 * 1.15 + 0.12
                    let length = reach * (0.55 + next() * 0.45) * (1 - Double(i) * 0.06)
                    var path = Path()
                    path.move(to: origin)
                    let tip = CGPoint(x: origin.x + dirX * length * cos(angle), y: origin.y + dirY * length * sin(angle))
                    path.addLine(to: tip)
                    for step in stride(from: 0.28, through: 0.9, by: 0.2) {
                        let base = CGPoint(x: origin.x + (tip.x - origin.x) * step, y: origin.y + (tip.y - origin.y) * step)
                        let arm = length * 0.20 * (1 - step)
                        for side in [1.0, -1.0] {
                            var branch = Path()
                            branch.move(to: base)
                            branch.addLine(to: CGPoint(x: base.x + dirX * arm * cos(angle + side * 0.6),
                                                       y: base.y + dirY * arm * sin(angle + side * 0.6)))
                            ctx.stroke(branch, with: .linearGradient(Gradient(colors: [Tone.ice.opacity(0.16 * breath), .clear]),
                                                                     startPoint: base, endPoint: CGPoint(x: base.x + dirX * arm, y: base.y + dirY * arm)), lineWidth: 0.6)
                        }
                    }
                    ctx.stroke(path, with: .linearGradient(Gradient(colors: [Tone.ice.opacity(0.22 * breath), Tone.ice.opacity(0.02)]),
                                                          startPoint: origin, endPoint: tip), lineWidth: 0.7)
                }
        }
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct Sheen: View {
    var duration: Double = 9
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View { SheenLayer(duration: duration, animated: !reduce).allowsHitTesting(false).accessibilityHidden(true) }
}

/// Faint vertical rule used between panes.
struct Rule: View {
    var body: some View { Rectangle().fill(LinearGradient(colors: [.clear, .white.opacity(0.10), Tone.ice.opacity(0.13), .white.opacity(0.10), .clear], startPoint: .top, endPoint: .bottom)).frame(width: 1) }
}

// MARK: - Entrances

struct Reveal<Content: View>: View {
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    @ViewState private var shown = false
    let content: () -> Content
    var body: some View {
        content()
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .blur(radius: shown ? 0 : 4)
            .onAppear {
                guard !shown else { return }
                if reduce { shown = true } else { withAnimation(.easeOut(duration: 0.5).delay(delay)) { shown = true } }
            }
    }
}

// MARK: - Surfaces

struct FrostPanel: ViewModifier {
    var radius: CGFloat = 22
    var tint: Double = 1
    var highlight: Bool = true
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(
                ZStack {
                    shape.fill(Tone.card)
                    shape.fill(LinearGradient(colors: [Color.white.opacity(0.018 * tint), .clear, Color.black.opacity(0.06)],
                                              startPoint: .top, endPoint: .bottom))
                    RadialGradient(colors: [.white.opacity(0.13 * tint), .white.opacity(0.05 * tint), .clear],
                                   center: .center, startRadius: 0, endRadius: 110)
                        .frame(width: 250, height: 240)
                        .blendMode(.plusLighter)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .offset(x: 70)
                        .clipShape(shape)
                }
            )
            .overlay(shape.strokeBorder(Color.white.opacity(0.022), lineWidth: 1))
            .overlay(alignment: .top) {
                if highlight { LinearGradient(colors: [.white.opacity(0.09), .white.opacity(0.20), .white.opacity(0.09)], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1).padding(.horizontal, radius).offset(y: 1) }
            }
            .clipShape(shape)
            .shadow(color: .black.opacity(0.38), radius: 22, y: 12)
    }
}

extension View {
    func frostPanel(radius: CGFloat = 22, tint: Double = 1, highlight: Bool = true) -> some View { modifier(FrostPanel(radius: radius, tint: tint, highlight: highlight)) }
}
