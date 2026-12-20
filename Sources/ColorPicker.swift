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
}

let colorPresets = ["#0A84FF", "#64D2FF", "#5E5CE6", "#BF5AF2", "#30D158", "#FFD60A",
                    "#FF9F0A", "#D97757", "#FF453A", "#F2F2F7"]

private let rainbow: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
    Color(hue: $0, saturation: 0.75, brightness: 0.97)
}

// A row of glass swatches plus a rainbow swatch that opens a hue strip.
struct ColorChoiceRow: View {
    let id: String
    let title: String
    @Binding var hex: String
    @ObservedObject var state: PickerState

    private var color: Color { Color(nsColor: NSColor(hex: hex) ?? .gray) }
    private var isCustom: Bool { !colorPresets.contains(hex.uppercased()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
            }
            HStack(spacing: 9) {
                ForEach(colorPresets, id: \.self) { p in
                    swatch(Color(nsColor: NSColor(hex: p)!), selected: hex.uppercased() == p) {
                        hex = p
                        if state.expanded == id { state.expanded = nil }
                    }
                }
                Button {
                    state.expanded = state.expanded == id ? nil : id
                } label: {
                    Circle()
                        .fill(AngularGradient(colors: rainbow, center: .center))
                        .frame(width: 22, height: 22)
                        .overlay(Image(systemName: "plus").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.5), radius: 1))
                        .overlay(Circle().stroke(Color.white, lineWidth: isCustom ? 2 : 0).padding(-4))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(t("Свой цвет", "Custom colour"))
            }
            if state.expanded == id {
                HueStrip(hex: $hex)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: state.expanded)
    }

    private func swatch(_ c: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(c)
                .frame(width: 22, height: 22)
                .glassEffect(.regular.tint(c.opacity(0.6)).interactive(), in: Circle())
                .overlay(Circle().stroke(Color.white, lineWidth: selected ? 2 : 0).padding(-4))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

// Rainbow capsule with a knob; dragging picks the hue.
struct HueStrip: View {
    @Binding var hex: String

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let knob: CGFloat = 20
            let hue = NSColor(hex: hex)?.hueValue ?? 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: rainbow, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 12)
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                Circle()
                    .fill(Color(nsColor: NSColor(hex: hex) ?? .gray))
                    .frame(width: knob, height: knob)
                    .overlay(Circle().stroke(Color.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.35), radius: 3)
                    .offset(x: CGFloat(hue) * (w - knob))
            }
            .frame(height: knob)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let h = min(0.999, max(0, (v.location.x - knob / 2) / max(1, w - knob)))
                hex = NSColor(hue: h, saturation: 0.75, brightness: 0.97, alpha: 1).hex
            })
        }
        .frame(height: 20)
    }
}
