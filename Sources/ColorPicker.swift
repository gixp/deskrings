import AppKit
import SwiftUI

// MARK: - Hex colours

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
    var hueValue: Double { Double((usingColorSpace(.sRGB) ?? self).hueComponent) }
}

// Which colour row has its custom hue strip open (one at a time).
final class PickerState: ObservableObject {
    @Published var expanded: String?
    @Published var tab = 0          // settings tab
    var hues: [String: Double] = [:] // last hue per row: grey and black have none
}

let colorPresets = ["#0A84FF", "#64D2FF", "#5E5CE6", "#BF5AF2", "#30D158", "#FFD60A",
                    "#FF9F0A", "#D97757", "#FF453A", "#F2F2F7"]

let rainbow: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
    Color(hue: $0, saturation: 0.75, brightness: 0.97)
}

// One colour setting. Closed: the current colour and a "Change colour" button.
// Open: preset swatches, then hue, saturation (white → pure) and brightness
// (black → bright) strips.
struct ColorChoiceRow: View {
    let id: String
    let title: String
    @Binding var hex: String
    @ObservedObject var state: PickerState

    private var ns: NSColor { (NSColor(hex: hex) ?? .gray).usingColorSpace(.sRGB) ?? .gray }
    private var color: Color { Color(nsColor: ns) }
    private var open: Bool { state.expanded == id }
    private var hsb: (h: Double, s: Double, b: Double) {
        let s = Double(ns.saturationComponent), b = Double(ns.brightnessComponent)
        let h = (s < 0.02 || b < 0.02) ? (state.hues[id] ?? Double(ns.hueComponent)) : Double(ns.hueComponent)
        return (h, s, b)
    }
    private func set(h: Double? = nil, s: Double? = nil, b: Double? = nil) {
        let c = hsb
        state.hues[id] = h ?? c.h
        hex = NSColor(hue: CGFloat(h ?? c.h), saturation: CGFloat(s ?? c.s),
                      brightness: CGFloat(b ?? c.b), alpha: 1).hex
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                // preview: a small ring in the chosen colour
                ZStack {
                    Circle().stroke(Color.white.opacity(0.18), lineWidth: 3.5)
                    Circle().trim(from: 0, to: 0.7)
                        .stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 20, height: 20)
                Text(title).font(.system(size: 13))
                Spacer()
                Circle().fill(color).frame(width: 18, height: 18)
                    .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
                Button(open ? t("Готово", "Done") : t("Изменить цвет", "Change colour")) {
                    state.expanded = open ? nil : id
                }
            }
            if open {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 9) {
                        ForEach(colorPresets, id: \.self) { p in
                            let c = Color(nsColor: NSColor(hex: p)!)
                            Button { hex = p } label: {
                                Circle().fill(c).frame(width: 22, height: 22)
                                    .glassEffect(.regular.tint(c.opacity(0.6)).interactive(), in: Circle())
                                    .overlay(Circle().stroke(Color.white, lineWidth: hex.uppercased() == p ? 2 : 0).padding(-4))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    let c = hsb
                    StripSlider(label: t("Оттенок", "Hue"), value: c.h,
                                colors: rainbow, knob: color) { set(h: min(0.999, $0)) }
                    StripSlider(label: t("Насыщенность", "Saturation"), value: c.s,
                                colors: [Color(hue: c.h, saturation: 0, brightness: c.b),
                                         Color(hue: c.h, saturation: 1, brightness: c.b)],
                                knob: color) { set(s: $0) }
                    StripSlider(label: t("Яркость", "Brightness"), value: c.b,
                                colors: [.black, Color(hue: c.h, saturation: c.s, brightness: 1)],
                                knob: color) { set(b: $0) }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: state.expanded)
    }
}

// A gradient capsule with a knob; dragging sets a value from 0 to 1.
struct StripSlider: View {
    let label: String
    let value: Double
    let colors: [Color]
    let knob: Color
    let onChange: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((value * 100).rounded()))%").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let w = geo.size.width
                let k: CGFloat = 20
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                        .frame(height: 12)
                        .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                    Circle()
                        .fill(knob)
                        .frame(width: k, height: k)
                        .overlay(Circle().stroke(Color.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.35), radius: 3)
                        .offset(x: CGFloat(value) * (w - k))
                }
                .frame(height: k)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    onChange(Double(min(1, max(0, (v.location.x - k / 2) / max(1, w - k)))))
                })
            }
            .frame(height: 20)
        }
    }
}
