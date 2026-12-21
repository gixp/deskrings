// Per-process load for the popup: CPU, memory and GPU share of each process,
// and closing a process.

import AppKit
import SwiftUI
import IOKit

let demoMode = ProcessInfo.processInfo.environment["DR_DEMO"] != nil   // fake numbers for screenshots

enum Metric: Int { case cpu = 0, ram = 1, gpu = 2
    var title: String { ["CPU", "RAM", "GPU"][rawValue] }
}

struct ProcRow: Identifiable, Equatable {
    let pid: pid_t
    let name: String
    let value: Double          // share of the whole machine, 0…1
    var id: pid_t { pid }
}

final class ProcessSampler {
    private var prevCPU: [pid_t: UInt64] = [:]      // ns of CPU time
    private var prevGPU: [pid_t: UInt64] = [:]      // ns of GPU time
    private var prevWall: UInt64 = 0
    private var names: [pid_t: String] = [:]
    private let timebase: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()
    private let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
    private let physical = Double(ProcessInfo.processInfo.physicalMemory)

    private func allPids() -> [pid_t] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(0, got)))).filter { $0 > 0 }
    }

    func name(_ pid: pid_t) -> String {
        if let n = names[pid] { return n }
        var n: String
        if let app = NSRunningApplication(processIdentifier: pid), let ln = app.localizedName {
            n = ln
        } else {
            var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 {
                n = (String(cString: buf) as NSString).lastPathComponent
            } else {
                var short = [CChar](repeating: 0, count: 256)
                proc_name(pid, &short, 256)
                n = String(cString: short)
            }
            let friendly = ["com.apple.WebKit.WebContent": "Web Content",
                            "com.apple.WebKit.GPU": "Web GPU",
                            "com.apple.WebKit.Networking": "Web Networking"]
            n = friendly[n] ?? n
        }
        names[pid] = n
        return n
    }

    private func gpuTimes() -> [pid_t: UInt64] {
        var out: [pid_t: UInt64] = [:]
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return out }
        defer { IOObjectRelease(iter) }
        var acc = IOIteratorNext(iter)
        while acc != 0 {
            var children: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(acc, kIOServicePlane, &children) == KERN_SUCCESS {
                var c = IOIteratorNext(children)
                while c != 0 {
                    if let creator = IORegistryEntryCreateCFProperty(c, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? String,
                       let pidStr = creator.split(separator: ",").first?.split(separator: " ").last,
                       let pid = pid_t(pidStr),
                       let usage = IORegistryEntryCreateCFProperty(c, "AppUsage" as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? [[String: Any]] {
                        for u in usage {
                            if let t = (u["accumulatedGPUTime"] as? NSNumber)?.uint64Value { out[pid, default: 0] += t }
                        }
                    }
                    IOObjectRelease(c)
                    c = IOIteratorNext(children)
                }
                IOObjectRelease(children)
            }
            IOObjectRelease(acc)
            acc = IOIteratorNext(iter)
        }
        return out
    }

    /// Takes a sample; values are shares since the previous call (memory is current).
    func sample() -> [Metric: [ProcRow]] {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let wall = prevWall == 0 ? 0 : Double(now - prevWall)
        prevWall = now
        var cpu: [ProcRow] = [], ram: [ProcRow] = [], gpu: [ProcRow] = []
        var newCPU: [pid_t: UInt64] = [:]
        for pid in allPids() {
            var ri = rusage_info_v4()
            let r = withUnsafeMutablePointer(to: &ri) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard r == 0 else { continue }
            let ticks = ri.ri_user_time + ri.ri_system_time
            let ns = ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
            newCPU[pid] = ns
            if wall > 0, let p = prevCPU[pid], ns > p {
                let v = Double(ns - p) / (wall * cores)
                if v > 0.0005 { cpu.append(ProcRow(pid: pid, name: name(pid), value: min(1, v))) }
            }
            let m = Double(ri.ri_phys_footprint) / physical
            if m > 0.001 { ram.append(ProcRow(pid: pid, name: name(pid), value: m)) }
        }
        prevCPU = newCPU
        let g = gpuTimes()
        if wall > 0 {
            for (pid, t) in g {
                if let p = prevGPU[pid], t > p {
                    let v = Double(t - p) / wall
                    if v > 0.0005 { gpu.append(ProcRow(pid: pid, name: name(pid), value: min(1, v))) }
                }
            }
        }
        prevGPU = g
        let top: ([ProcRow]) -> [ProcRow] = { Array($0.sorted { $0.value > $1.value }.prefix(10)) }
        return [.cpu: top(cpu), .ram: top(ram), .gpu: top(gpu)]
    }
}

// MARK: - Popup

final class PopupModel: ObservableObject {
    @Published var metric: Metric = .cpu
    @Published var rows: [ProcRow] = []
    @Published var total: Double = 0
    @Published var loading = true
    @Published var hovered: pid_t?
    @Published var message: String?
    var onKill: (ProcRow, Bool) -> Void = { _, _ in }
    var onHeight: (CGFloat) -> Void = { _ in }
}

// Interface language: the setting ("system", "ru", "en"), else the system's. Read at launch.
let ru: Bool = {
    switch UserDefaults.standard.string(forKey: "language") {
    case "ru": return true
    case "en": return false
    default: return (Locale.preferredLanguages.first ?? "en").hasPrefix("ru")
    }
}()
func t(_ r: String, _ e: String) -> String { ru ? r : e }

struct PopupView: View {
    @ObservedObject var m: PopupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(m.metric.title).font(.system(size: 13, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            HStack {
                Text(ru ? "Процесс" : "Process")
                Spacer()
                Text(ru ? "Нагрузка" : "Usage")
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.bottom, 4)

            if m.loading {
                Text(ru ? "Считаю…" : "Measuring…")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(14)
            } else if m.rows.isEmpty {
                Text(ru ? "Нет заметной нагрузки" : "Nothing notable")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(14)
            }
            ForEach(m.rows) { row in
                ProcRowView(row: row, m: m)
            }
            if let msg = m.message {
                Text(msg).font(.system(size: 11)).foregroundStyle(.orange)
                    .padding(.horizontal, 14).padding(.top, 4)
            }
            Spacer(minLength: 8)
        }
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in m.onHeight(h) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct ProcRowView: View {
    let row: ProcRow
    @ObservedObject var m: PopupModel

    var icon: NSImage? {
        if let app = NSRunningApplication(processIdentifier: row.pid), let i = app.icon { return i }
        if demoMode {
            let ids = ["Xcode": "com.apple.dt.Xcode", "Safari Web Content": "com.apple.Safari", "Music": "com.apple.Music",
                       "Notes": "com.apple.Notes", "Mail": "com.apple.mail", "Finder": "com.apple.finder",
                       "Photos": "com.apple.Photos", "Calendar": "com.apple.iCal"]
            if let id = ids[row.name], let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return nil
    }

    var body: some View {
        let hovered = m.hovered == row.pid
        HStack(spacing: 8) {
            Group {
                if let icon { Image(nsImage: icon).resizable() }
                else { Image(systemName: "gearshape").resizable().foregroundStyle(.secondary).padding(2) }
            }
            .frame(width: 16, height: 16)
            Text(row.name)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(String(format: row.value < 0.1 ? "%.1f%%" : "%.0f%%", row.value * 100))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
            if hovered {
                Button {
                    m.onKill(row, NSEvent.modifierFlags.contains(.option))
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.red.opacity(0.9)))
                }
                .buttonStyle(.plain)
                .help(ru ? "Завершить процесс (⌥ — принудительно)" : "Quit process (⌥ to force)")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7).fill(hovered ? Color.primary.opacity(0.10) : .clear)
            .padding(.horizontal, 6))
        .contentShape(Rectangle())
        .onHover { h in
            if h { m.hovered = row.pid } else if m.hovered == row.pid { m.hovered = nil }
        }
    }
}

final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

final class FirstMouseHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Shows the process list next to a ring and keeps it fresh while open.
final class PopupController {
    let model = PopupModel()
    let sampler = ProcessSampler()
    let panel: PopupPanel
    private var timer: Timer?
    private var monitors: [Any] = []
    private var anchor: NSRect = .zero
    private var leftEdge: CGFloat = 0
    private var ringRect: NSRect = .zero
    private var column = false
    private var height: CGFloat = 0
    private var shown = false
    private var wantOpen = false
    var totals: () -> [Double] = { [0, 0, 0] }
    var isOpen: Bool { wantOpen }

    init() {
        panel = PopupPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false          // the glass draws its own; a window shadow would be square
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        let host = FirstMouseHost(rootView: PopupView(m: model))
        host.sizingOptions = []
        panel.contentView = host
        model.onKill = { [weak self] row, force in self?.kill(row, force: force) }
        // The window follows the content's real height; it appears only once that is known.
        model.onHeight = { [weak self] h in
            guard let self, h > 1, abs(h - self.height) > 0.5 else { return }
            self.height = h
            self.place()
            self.showIfReady()
        }
    }

    func toggle(_ metric: Metric, near ring: NSRect, leftEdge: CGFloat, ringRect: NSRect = .zero, column: Bool = false) {
        self.leftEdge = leftEdge
        self.ringRect = ringRect
        self.column = column
        if isOpen && model.metric == metric { close(); return }
        model.metric = metric
        model.rows = []
        model.loading = true
        model.message = nil
        anchor = ring
        _ = sampler.sample()          // first sample starts the clock
        refreshTotals()
        wantOpen = true
        shown = false
        // on screen but invisible, so SwiftUI lays the content out and reports its height
        panel.alphaValue = 0
        place()
        panel.orderFrontRegardless()
        timer?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.refresh() }
        if monitors.isEmpty {
            // a click anywhere else closes the list
            if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
                self?.close()
            }) { monitors.append(g) }
        }
    }

    func close() {
        timer?.invalidate(); timer = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        panel.orderOut(nil)
        wantOpen = false
        shown = false
        model.hovered = nil
    }

    // Fade in once the list is loaded and the window has its real size.
    private func showIfReady() {
        guard wantOpen, !shown, !model.loading, height > 1 else { return }
        shown = true
        place()
        // a short pause lets the glass render at its final size and shape,
        // so the first visible frame is already the finished card
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.wantOpen else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.panel.animator().alphaValue = 1
            }
        }
    }

    private func refreshTotals() { model.total = totals()[model.metric.rawValue] }

    private func refresh() {
        guard isOpen else { return }
        if demoMode {
            let names = ["Xcode", "Safari Web Content", "Photos", "Music", "Notes", "Mail", "Calendar", "Finder"]
            let base: [Double] = [0.142, 0.081, 0.055, 0.031, 0.018, 0.012, 0.009, 0.006]
            model.rows = zip(names, base).enumerated().map { ProcRow(pid: pid_t(90000 + $0.offset), name: $0.element.0, value: $0.element.1) }
            model.loading = false
            refreshTotals(); place(); showIfReady()
            return
        }
        let all = sampler.sample()
        model.rows = all[model.metric] ?? []
        model.loading = false
        refreshTotals()
        place()
        DispatchQueue.main.async { [weak self] in self?.showIfReady() }
    }

    private func place() {
        let size = NSSize(width: 300, height: max(height, 60))
        let vf = (NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main!).visibleFrame
        if column {
            // in a column the list opens beside the ring (toward the wider side),
            // top level with the ring's top, so it never covers the other rings
            let right = ringRect.midX < vf.midX
            var x = right ? anchor.maxX + 10 : anchor.minX - 10 - size.width
            var y = ringRect.maxY - size.height
            x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
            y = min(max(y, vf.minY + 8), vf.maxY - size.height - 8)
            panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
            return
        }
        var x = leftEdge
        var y = anchor.minY - 8 - size.height                 // below the ring
        if y < vf.minY { y = anchor.maxY + 8 }                // no room: above
        x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
        y = min(max(y, vf.minY + 8), vf.maxY - size.height - 8)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    private func kill(_ row: ProcRow, force: Bool) {
        let r = Darwin.kill(row.pid, force ? SIGKILL : SIGTERM)
        if r != 0 {
            model.message = errno == EPERM
                ? (ru ? "Нет прав завершить «\(row.name)»" : "Not allowed to quit “\(row.name)”")
                : (ru ? "Не получилось завершить «\(row.name)»" : "Could not quit “\(row.name)”")
        } else {
            model.message = nil
            model.rows.removeAll { $0.pid == row.pid }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.refresh() }
    }
}


// The bundle's own icon file, read directly: the system icon cache can lag behind a rebuild.
let appIcon: NSImage = {
    if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let img = NSImage(contentsOf: url) { return img }
    return NSApp.applicationIconImage
}()
