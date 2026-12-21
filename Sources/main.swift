// DeskRings: CPU, RAM and GPU load as three rings drawn straight on the
// desktop. No background, on every Space, always below app windows.
// Click a ring for the processes behind it; hold Command to move the rings.
//
// Colour: grey (by default), yellow above 80 %, red from 95 %.

import AppKit
import SwiftUI
import IOKit
import Combine

// MARK: - Metrics

final class Metrics {
    private var prevTicks: [UInt32]?

    /// Share of CPU time not idle since the previous call, all cores together.
    func cpu() -> Double {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return 0 }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var ticks: [UInt32] = []
        for i in 0..<Int(infoCount) { ticks.append(UInt32(bitPattern: info[i])) }
        defer { prevTicks = ticks }
        guard let prev = prevTicks, prev.count == ticks.count else { return 0 }
        var busy: UInt64 = 0, total: UInt64 = 0
        let states = Int(CPU_STATE_MAX)
        for cpu in 0..<Int(count) {
            for s in 0..<states {
                let d = UInt64(ticks[cpu * states + s] &- prev[cpu * states + s])
                total += d
                if s != Int(CPU_STATE_IDLE) { busy += d }
            }
        }
        return total == 0 ? 0 : Double(busy) / Double(total)
    }

    /// Memory in use the way Activity Monitor counts it: app memory + wired + compressed.
    func ram() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let page = Double(vm_kernel_page_size)
        let app = Double(stats.internal_page_count) - Double(stats.purgeable_count)
        let used = (app + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
        return min(1, max(0, used / Double(ProcessInfo.processInfo.physicalMemory)))
    }

    /// GPU busy share reported by the graphics driver ("Device Utilization %").
    func gpu() -> Double {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(iter) }
        var best = 0.0
        var service = IOIteratorNext(iter)
        while service != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let perf = dict["PerformanceStatistics"] as? [String: Any],
               let util = (perf["Device Utilization %"] as? NSNumber)?.doubleValue {
                best = max(best, util / 100)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
        return min(1, best)
    }
}

// MARK: - Settings

final class DeskSettings: ObservableObject {
    static let shared = DeskSettings()
    private let d = UserDefaults.standard
    @Published var ringSize: Double { didSet { d.set(ringSize, forKey: "ringSize") } }
    @Published var valueSize: Double { didSet { d.set(valueSize, forKey: "valueSize") } }
    @Published var captionSize: Double { didSet { d.set(captionSize, forKey: "captionSize") } }
    @Published var vertical: Bool { didSet { d.set(vertical, forKey: "vertical") } }
    @Published var thickness: Double { didSet { d.set(thickness, forKey: "thickness") } }
    @Published var launchAtLogin: Bool { didSet { LoginItem.set(launchAtLogin) } }
    @Published var language: String {
        didSet {
            guard language != oldValue else { return }
            d.set(language, forKey: "language"); d.synchronize()
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "sleep 0.6; open \"$0\" --args --settings", Bundle.main.bundlePath]
            try? p.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { exit(0) }
        }
    }
    @Published var colorNormal: String { didSet { d.set(colorNormal, forKey: "colorNormal") } }
    @Published var colorHigh: String { didSet { d.set(colorHigh, forKey: "colorHigh") } }
    @Published var colorCritical: String { didSet { d.set(colorCritical, forKey: "colorCritical") } }
    func resetColors() { colorNormal = "#979797"; colorHigh = "#FFD60A"; colorCritical = "#FF453A" }

    private init() {
        // demo mode (screenshots) ignores the saved settings
        let d = ProcessInfo.processInfo.environment["DR_DEMO"] != nil ? UserDefaults(suiteName: "deskrings.demo")! : UserDefaults.standard
        func num(_ k: String, _ def: Double) -> Double { d.object(forKey: k) == nil ? def : d.double(forKey: k) }
        ringSize = num("ringSize", 44)
        valueSize = num("valueSize", 10.2)
        captionSize = num("captionSize", 11.5)
        vertical = d.object(forKey: "vertical") == nil ? true : d.bool(forKey: "vertical")
        thickness = num("thickness", 4.7)
        launchAtLogin = LoginItem.isOn
        language = d.string(forKey: "language") ?? "system"
        colorNormal = d.string(forKey: "colorNormal") ?? "#979797"
        colorHigh = d.string(forKey: "colorHigh") ?? "#FFD60A"
        colorCritical = d.string(forKey: "colorCritical") ?? "#FF453A"
    }

    func resetSizes() { ringSize = 44; valueSize = 10.2; captionSize = 11.5; thickness = 4.7 }
}

enum LoginItem {
    static let label = "local.deskrings"
    static var path: String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }
    static var isOn: Bool { FileManager.default.fileExists(atPath: path) }
    static func set(_ on: Bool) {
        if on {
            guard !isOn else { return }
            let exe = Bundle.main.executablePath ?? NSHomeDirectory() + "/Applications/DeskRings.app/Contents/MacOS/DeskRings"
            let plist: [String: Any] = ["Label": label, "ProgramArguments": [exe], "RunAtLoad": true,
                                        "KeepAlive": ["SuccessfulExit": false], "ProcessType": "Interactive"]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        } else {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}

// MARK: - Ring

func loadColor(_ v: Double) -> NSColor {
    let s = DeskSettings.shared
    if v >= 0.95 { return NSColor(hex: s.colorCritical) ?? .systemRed }
    if v > 0.80 { return NSColor(hex: s.colorHigh) ?? .systemYellow }
    return NSColor(hex: s.colorNormal) ?? .systemBlue
}

final class RingView: NSView {
    private let disk = CAShapeLayer()       // almost invisible: makes the whole ring clickable
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let valueLabel = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private var current = 0.0
    var onClick: (() -> Void)?
    var moveMode = false

    var ringSize: CGFloat = 66
    var valueSize: CGFloat = 16 { didSet { set(current) } }
    var captionSize: CGFloat = 11 { didSet { caption.font = .systemFont(ofSize: captionSize, weight: .semibold) } }
    var thickness: CGFloat = 6
    var lineWidth: CGFloat { min(thickness, ringSize * 0.3) }
    var preferredSize: NSSize { NSSize(width: max(ringSize, captionSize * 4) + 8, height: ringSize + captionSize + 12) }

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        disk.fillColor = NSColor.white.withAlphaComponent(0.006).cgColor
        layer?.addSublayer(disk)
        for l in [track, arc] {
            l.fillColor = nil
            l.lineCap = .round
            layer?.addSublayer(l)
        }
        track.strokeColor = NSColor.white.withAlphaComponent(0.18).cgColor
        arc.strokeEnd = 0
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.7)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = .zero
        for f in [valueLabel, caption] {
            f.alignment = .center
            f.textColor = .white
            f.shadow = shadow
            addSubview(f)
        }
        caption.stringValue = title
        caption.font = .systemFont(ofSize: captionSize, weight: .semibold)
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 3
        layer?.shadowOffset = .zero
        set(0)
    }
    required init?(coder: NSCoder) { fatalError() }

    var ringRect: CGRect {
        CGRect(x: (bounds.width - ringSize) / 2, y: bounds.height - ringSize, width: ringSize, height: ringSize)
    }

    override func layout() {
        super.layout()
        let s = ringSize, rr = ringRect
        let r = s / 2 - lineWidth / 2
        let c = CGPoint(x: rr.midX, y: rr.midY)
        let path = CGMutablePath()
        path.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        disk.frame = bounds; disk.path = CGPath(ellipseIn: rr, transform: nil)
        track.frame = bounds; track.path = path; track.lineWidth = lineWidth
        arc.frame = bounds; arc.path = path; arc.lineWidth = lineWidth
        CATransaction.commit()
        let h = valueSize * 1.4
        // the digits' optical centre sits a little below the line box centre
        valueLabel.frame = CGRect(x: rr.minX - 10, y: c.y - h / 2 - valueSize * 0.05, width: s + 20, height: h)
        caption.frame = CGRect(x: 0, y: 0, width: bounds.width, height: captionSize * 1.45)
    }

    func set(_ v: Double) {
        current = v
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let text = NSMutableAttributedString(string: "\(Int((v * 100).rounded()))", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: valueSize, weight: .bold), .paragraphStyle: center])
        text.append(NSAttributedString(string: "%", attributes: [
            .font: NSFont.systemFont(ofSize: valueSize * 0.62, weight: .bold), .paragraphStyle: center]))
        valueLabel.attributedStringValue = text
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.8)
        arc.strokeEnd = CGFloat(max(0.005, v))
        arc.strokeColor = loadColor(v).cgColor
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return ringRect.insetBy(dx: -4, dy: -4).contains(p) || (p.y < captionSize * 1.6 && bounds.contains(p)) ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { if moveMode { super.mouseDown(with: e) } }
    override func mouseUp(with e: NSEvent) { if moveMode { super.mouseUp(with: e) } else { onClick?() } }
}

// MARK: - Window on the desktop

final class DeskPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// Content view. Clicks reach the rings; everything else falls through to the
// desktop. While Command is held it shows a frame and the whole block drags.
final class DragView: NSView {
    var onMoved: (() -> Void)?
    var menuProvider: (() -> NSMenu)?
    private var start: NSPoint?
    private var origin: NSPoint?
    private let frameLayer = CAShapeLayer()

    var moveMode = false {
        didSet {
            guard moveMode != oldValue else { return }
            for case let r as RingView in subviews { r.moveMode = moveMode }
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.15)
            frameLayer.opacity = moveMode ? 1 : 0
            CATransaction.commit()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        frameLayer.fillColor = NSColor.white.withAlphaComponent(0.08).cgColor
        frameLayer.strokeColor = NSColor.white.withAlphaComponent(0.7).cgColor
        frameLayer.lineWidth = 1.5
        frameLayer.lineDashPattern = [6, 4]
        frameLayer.opacity = 0
        layer?.addSublayer(frameLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        frameLayer.frame = bounds
        frameLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), cornerWidth: 16, cornerHeight: 16, transform: nil)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if moveMode { return frame.contains(point) ? self : nil }
        return super.hitTest(point) is RingView ? super.hitTest(point) : nil
    }
    var isDragging: Bool { start != nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { start = NSEvent.mouseLocation; origin = window?.frame.origin }
    override func mouseDragged(with e: NSEvent) {
        guard let s = start, let o = origin else { return }
        let m = NSEvent.mouseLocation
        window?.setFrameOrigin(NSPoint(x: o.x + m.x - s.x, y: o.y + m.y - s.y))
    }
    override func mouseUp(with e: NSEvent) { if start != nil { onMoved?() }; start = nil }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

// MARK: - Settings window

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13))
                Spacer()
                Text(value < 10 ? String(format: "%.1f pt", value) : "\(Int(value.rounded())) pt")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

struct SettingsView: View {
    @ObservedObject var s = DeskSettings.shared
    @ObservedObject var picker: PickerState
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(nsImage: appIcon).resizable().frame(width: 34, height: 34)
                Text("DeskRings").font(.system(size: 17, weight: .semibold))
            }
            Picker("", selection: $picker.tab) {
                Text(t("Размеры", "Sizes")).tag(0)
                Text(t("Цвета", "Colours")).tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if picker.tab == 0 {
                Card {
                    SliderRow(title: t("Размер кольца", "Ring size"), value: $s.ringSize, range: 36...140)
                    SliderRow(title: t("Размер процента", "Percentage size"), value: $s.valueSize, range: 9...40)
                    SliderRow(title: t("Размер подписи", "Label size"), value: $s.captionSize, range: 8...24)
                    SliderRow(title: t("Толщина кольца", "Ring thickness"), value: $s.thickness, range: 2...20)
                    HStack { Spacer(); Button(t("Сбросить размеры", "Reset sizes")) { s.resetSizes() } }
                }
                Card {
                    HStack {
                        Text(t("Расположение", "Layout")).font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $s.vertical) {
                            Text(t("В ряд", "Row")).tag(false)
                            Text(t("Столбиком", "Column")).tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    HStack {
                        Text(t("Язык", "Language")).font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $s.language) {
                            Text(t("Как в системе", "System")).tag("system")
                            Text("Русский").tag("ru")
                            Text("English").tag("en")
                        }
                        .labelsHidden().fixedSize()
                    }
                    HStack {
                        Text(t("Запускать при входе в систему", "Open at login")).font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: $s.launchAtLogin).toggleStyle(.switch).labelsHidden()
                    }
                }
            } else {
                Card {
                    ColorChoiceRow(id: "normal", title: t("Обычная нагрузка", "Normal load"), hex: $s.colorNormal, state: picker)
                    ColorChoiceRow(id: "high", title: t("Выше 80%", "Above 80%"), hex: $s.colorHigh, state: picker)
                    ColorChoiceRow(id: "critical", title: t("От 95%", "From 95%"), hex: $s.colorCritical, state: picker)
                    HStack { Spacer(); Button(t("Сбросить цвета", "Reset colours")) { s.resetColors() } }
                }
            }
            HStack {
                Text(t("Двигать кольца: зажми ⌘ и тащи.\nКлик по кольцу: список процессов.",
                       "Move the rings: hold ⌘ and drag.\nClick a ring: its processes."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(t("Выйти", "Quit")) { NSApp.terminate(nil) }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 2)
        .padding(.bottom, 20)
        .frame(width: 460)
    }
}

final class SettingsWindow: NSObject {
    private var window: NSWindow?
    private var controller: NSHostingController<SettingsView>?
    private let picker: PickerState = {
        let p = PickerState()
        p.tab = Int(ProcessInfo.processInfo.environment["DR_TAB"] ?? "0") ?? 0   // test hook
        p.expanded = ProcessInfo.processInfo.environment["DR_OPEN"]               // test hook
        return p
    }()
    private var sink: Any?

    func show() {
        if window == nil {
            let c = NSHostingController(rootView: SettingsView(picker: picker))
            let size = c.sizeThatFits(in: NSSize(width: 460, height: 2000))
            let host = c.view
            host.frame = NSRect(origin: .zero, size: size)
            host.autoresizingMask = [.width, .height]
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = 26
            glass.contentView = host
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.toolbar = NSToolbar(identifier: "settings")
            w.toolbarStyle = .unified
            w.isMovableByWindowBackground = true
            w.isOpaque = false
            w.backgroundColor = .clear
            w.contentView = glass
            w.setContentSize(size)
            w.isReleasedWhenClosed = false
            w.level = .floating
            w.center()
            controller = c
            window = w
            sink = picker.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.fit() } }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    // Keeps the top edge in place while the height follows the tab.
    private func fit() {
        guard let w = window, let c = controller else { return }
        let size = c.sizeThatFits(in: NSSize(width: 460, height: 2000))
        let nf = w.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        var f = w.frame
        f.origin.y += f.height - nf.height
        f.size = nf.size
        w.setFrame(f, display: true, animate: true)
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate {
    let metrics = Metrics()
    let settings = DeskSettings.shared
    let popup = PopupController()
    let settingsWindow = SettingsWindow()
    var panel: DeskPanel!
    var host: DragView!
    var rings: [RingView] = []
    var values: [Double] = [0, 0, 0]
    var timer: Timer?
    var keyTimer: Timer?
    var cancellables: [AnyCancellable] = []
    let d = UserDefaults.standard

    func applicationDidFinishLaunching(_ n: Notification) {
        panel = DeskPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Above the wallpaper and desktop icons, below every app window.
        panel.level = ProcessInfo.processInfo.environment["DR_FLOAT"] != nil ? .floating
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        host = DragView(frame: .zero)
        host.onMoved = { [weak self] in self?.savePosition() }
        host.menuProvider = { [weak self] in self?.makeMenu() ?? NSMenu() }
        panel.contentView = host
        rings = ["CPU", "RAM", "GPU"].map { RingView(title: $0) }
        for (i, r) in rings.enumerated() {
            host.addSubview(r)
            r.onClick = { [weak self] in self?.openPopup(i) }
        }
        popup.totals = { [weak self] in self?.values ?? [0, 0, 0] }
        applySizes()
        panel.orderFrontRegardless()
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.tick() }
        // Command held = move mode. Reading the modifier state needs no permission.
        keyTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let cmd = NSEvent.modifierFlags.contains(.command)
            // keep a drag going even if Command is let go before the mouse button
            if cmd != self.host.moveMode && !self.host.isDragging { self.host.moveMode = cmd }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.layoutRings() }
        cancellables.append(settings.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.applySizes() }
        })
        if CommandLine.arguments.contains("--settings") { settingsWindow.show() }
        // test hook: --popup <0|1|2> opens that ring's list
        if let i = CommandLine.arguments.firstIndex(of: "--popup"), i + 1 < CommandLine.arguments.count,
           let n = Int(CommandLine.arguments[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.openPopup(n) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show(); return false
    }

    func tick() {
        values = demoMode ? [0.42, 0.86, 0.97] : [metrics.cpu(), metrics.ram(), metrics.gpu()]
        for (r, x) in zip(rings, values) { r.set(x) }
    }

    func openPopup(_ i: Int) {
        let r = rings[i]
        let block = panel.convertToScreen(r.convert(r.bounds, to: nil))      // ring and its label
        let ringOnScreen = panel.convertToScreen(r.convert(r.ringRect, to: nil))
        // the list opens under the label, its left edge on the ring's left edge
        popup.toggle(Metric(rawValue: i) ?? .cpu, near: block, leftEdge: ringOnScreen.minX,
                     ringRect: ringOnScreen, column: settings.vertical)
    }

    func applySizes() {
        for r in rings {
            r.ringSize = CGFloat(settings.ringSize)
            r.valueSize = CGFloat(settings.valueSize)
            r.captionSize = CGFloat(settings.captionSize)
            r.thickness = CGFloat(settings.thickness)
            r.needsLayout = true
        }
        layoutRings()
    }

    func layoutRings() {
        let one = rings.first?.preferredSize ?? NSSize(width: 74, height: 90)
        let w = one.width, h = one.height, gap: CGFloat = max(10, CGFloat(settings.ringSize) * 0.24)
        let vertical = settings.vertical
        let pad: CGFloat = 6
        let size = vertical ? NSSize(width: w + 2 * pad, height: 3 * h + 2 * gap + 2 * pad)
                            : NSSize(width: 3 * w + 2 * gap + 2 * pad, height: h + 2 * pad)
        for (i, r) in rings.enumerated() {
            let o = CGFloat(i) * ((vertical ? h : w) + gap)
            r.frame = vertical ? NSRect(x: pad, y: size.height - pad - h - o, width: w, height: h)
                               : NSRect(x: pad + o, y: pad, width: w, height: h)
        }
        var topLeft: NSPoint
        if d.object(forKey: "x") != nil && !demoMode {
            topLeft = NSPoint(x: d.double(forKey: "x"), y: d.double(forKey: "y"))
            if !NSScreen.screens.contains(where: { $0.frame.contains(NSPoint(x: topLeft.x + 10, y: topLeft.y - 10)) }) {
                topLeft = defaultTopLeft(size)
            }
        } else {
            topLeft = defaultTopLeft(size)
        }
        panel.setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height), display: true)
    }

    // top-left corner of the desktop
    func defaultTopLeft(_ size: NSSize) -> NSPoint {
        let vf = (NSScreen.screens.first ?? NSScreen.main!).visibleFrame
        return NSPoint(x: vf.minX + 28, y: vf.maxY - 32)
    }

    func savePosition() {
        d.set(panel.frame.minX, forKey: "x")
        d.set(panel.frame.maxY, forKey: "y")
    }

    func makeMenu() -> NSMenu {
        let m = NSMenu()
        func item(_ title: String, _ sel: Selector) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: ""); i.target = self; m.addItem(i)
        }
        item(ru ? "Настройки…" : "Settings…", #selector(openSettings))
        item(settings.vertical ? (ru ? "В ряд" : "Row") : (ru ? "Столбиком" : "Column"), #selector(toggleOrientation))
        item(ru ? "Вернуть в угол" : "Reset position", #selector(resetPosition))
        m.addItem(.separator())
        item(ru ? "Выйти" : "Quit", #selector(quit))
        return m
    }

    @objc func openSettings() { settingsWindow.show() }
    @objc func toggleOrientation() { settings.vertical.toggle() }
    @objc func resetPosition() { d.removeObject(forKey: "x"); d.removeObject(forKey: "y"); layoutRings() }
    @objc func quit() { NSApp.terminate(nil) }
}

if CommandLine.arguments.contains("--print") {
    let m = Metrics()
    _ = m.cpu(); Thread.sleep(forTimeInterval: 1)
    print(String(format: "CPU %.0f%%  RAM %.0f%%  GPU %.0f%%", m.cpu() * 100, m.ram() * 100, m.gpu() * 100))
    if CommandLine.arguments.contains("--procs") {
        let s = ProcessSampler()
        _ = s.sample(); Thread.sleep(forTimeInterval: 1.5)
        let all = s.sample()
        for k in [Metric.cpu, .ram, .gpu] {
            print(k.title + ": " + (all[k] ?? []).prefix(5).map { "\($0.name) \(String(format: "%.1f", $0.value * 100))%" }.joined(separator: ", "))
        }
    }
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = App()
app.delegate = delegate
app.run()

