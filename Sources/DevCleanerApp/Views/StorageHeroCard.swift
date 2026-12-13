import SwiftUI
import DevCleanerCore

extension Color {
    static let huskInk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.35, green: 0.88, blue: 0.76, alpha: 1)
            : NSColor(srgbRed: 0.015, green: 0.43, blue: 0.37, alpha: 1)
    })
    static let huskAccent = Color(red: 0.02, green: 0.47, blue: 0.40)
    static let segments: [Color] = [
        .huskAccent, Color(red: 0.21, green: 0.39, blue: 0.81),
        Color(red: 0.52, green: 0.30, blue: 0.77), Color(red: 0.75, green: 0.30, blue: 0.28),
        Color(red: 0.62, green: 0.39, blue: 0.06), Color(red: 0.37, green: 0.43, blue: 0.50)
    ]
}

struct PageTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.system(size: 20, weight: .semibold)).tracking(-0.4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A stack of elliptical paths with a different tilt and radius at each depth.
struct HuskOrbit: View {
    @Environment(\.colorScheme) private var scheme
    var diameter: CGFloat = 172
    var variant: Variant = .full
    enum Variant { case full, separated, done }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var lifted = false
    var body: some View {
        Canvas { context, size in
            let dark = scheme == .dark
            let unit = size.width / 224
            context.scaleBy(x: unit, y: unit)
            context.translateBy(x: 112, y: 108)
            var shadow = context
            shadow.translateBy(x: 0, y: 94)
            shadow.scaleBy(x: 1, y: 0.145)
            shadow.fill(Path(ellipseIn: CGRect(x: -92, y: -92, width: 184, height: 184)),
                with: .radialGradient(Gradient(colors: [.black.opacity(dark ? 0.5 : 0.16), .clear]),
                                      center: .zero, startRadius: 0, endRadius: 92))
            context.fill(Path(ellipseIn: CGRect(x: -110, y: -110, width: 220, height: 220)),
                         with: .radialGradient(Gradient(colors: [Color.mint.opacity(0.13), .clear]),
                                               center: .zero, startRadius: 18, endRadius: 109))
            context.rotate(by: .degrees(-29))
            for layer in 0..<2 {
                if layer == 1 {
                    let ball = Path(ellipseIn: CGRect(x: -32, y: -32, width: 64, height: 64))
                    context.fill(ball, with: .radialGradient(
                        Gradient(colors: [Color(red: 0.91, green: 1, blue: 0.96),
                                          Color(red: 0.39, green: 0.96, blue: 0.77),
                                          Color(red: 0.07, green: 0.73, blue: 0.60),
                                          Color(red: 0.01, green: 0.33, blue: 0.35)]),
                        center: CGPoint(x: -7, y: -19), startRadius: 0, endRadius: 53))
                }
                for n in 0..<44 {
                    if variant == .separated && (15...28).contains(n) { continue }
                    if variant == .done && (8...35).contains(n) { continue }
                    let t = CGFloat(n) / 43
                    let a = t * .pi
                    let radius = 26 + 49 * sin(a)
                    var ring = Path()
                    for point in 0...80 {
                        let phase = (CGFloat(point) / 80 + CGFloat(layer)) * .pi
                        let wave = cos(phase)
                        let x = (t - 0.5) * 157 + 35 * sin(phase) * (1 - 0.33 * sin(a)) + 15 * wave * cos(a)
                        let y = radius * wave + 7 * sin(a * 2)
                        let p = CGPoint(x: x, y: y)
                        if point == 0 { ring.move(to: p) } else { ring.addLine(to: p) }
                    }
                    var pen = context
                    pen.opacity = (layer == 0 ? 0.33 : 0.94) * (0.50 + abs(cos(a)) * 0.50)
                    let ink = dark ? Color(red: 0.64, green: 0.89, blue: 1) : Color(red: 0.02, green: 0.19, blue: 0.26)
                    pen.stroke(ring, with: .linearGradient(Gradient(colors: [
                        ink, Color(red: 0.05, green: 0.72, blue: 0.61), ink
                    ]), startPoint: CGPoint(x: -72, y: -26), endPoint: CGPoint(x: 84, y: 39)),
                        lineWidth: 0.72 + pow(abs(cos(a)), 4) * 1.15)
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(lifted ? 1.035 : 1)
        .rotationEffect(.degrees(lifted ? 4 : 0))
        .onHover { inside in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.34)) { lifted = inside }
        }
        .accessibilityHidden(true)
    }
}

struct StorageSegment: Identifiable {
    let id: String
    let label: String
    let bytes: Int64
    let action: () -> Void
    var summary: String { "\(label) · \(ByteFormatting.string(from: bytes))" }
}

struct StorageHeroCard: View {
    let segments: [StorageSegment]
    let caption: String
    @ViewState private var hovered: String?

    var body: some View {
        let total = segments.reduce(Int64.zero) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { geo in
                let available = max(0, geo.size.width - CGFloat(segments.count - 1) * 3)
                HStack(spacing: 3) {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                        let width = available * CGFloat(segment.bytes) / CGFloat(max(total, 1))
                        Button(action: segment.action) {
                            RoundedRectangle(cornerRadius: min(6, width / 2), style: .continuous)
                                .fill(Color.segments[index % Color.segments.count])
                                .frame(width: width, height: 26)
                                .overlay {
                                    ViewThatFits(in: .horizontal) {
                                        Text(segment.label).font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.white).fixedSize().padding(.horizontal, 8)
                                        Color.clear
                                    }
                                }
                                .clipped()
                                .opacity(hovered == nil || hovered == segment.id ? 1 : 0.72)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(segment.summary)
                        .help(segment.summary)
                        .onHover { inside in
                            if inside { hovered = segment.id } else if hovered == segment.id { hovered = nil }
                        }
                    }
                }
            }
            .frame(height: 26)
            Text(segments.first { $0.id == hovered }?.summary ?? caption)
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                .frame(height: 16)
        }
    }
}

struct ScanningView: View {
    let model: AppViewModel
    var body: some View {
        VStack(spacing: 14) {
            HuskOrbit()
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(model.checkingMac ? "Checking app files…" : "Checking developer files…").font(.title2.weight(.semibold))
            }
            Text(model.scanProgressText).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if !model.checkingMac && model.discoveredDuringScanCount > 0 {
                Text("\(model.discoveredDuringScanCount) found").font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            Button("Stop", action: model.stopScan).controlSize(.large).padding(.top, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
