// powr — powrport CLI
// Uses the same SMC reading code as the app (powrport/SMC.swift, PowerReader.swift).
//
//   powr          live dashboard (q / Ctrl-C to quit)
//   powr --once   print current values once
//   powr --json   print current values as JSON

import Foundation
import Darwin

// MARK: - Colors

enum C {
    static var on = isatty(STDOUT_FILENO) == 1
    static func esc(_ s: String) -> String { on ? "\u{1B}[\(s)m" : "" }
    static var reset: String { esc("0") }
    static var bold: String { esc("1") }
    static var dim: String { esc("2") }
    static func fg(_ n: Int) -> String { esc("38;5;\(n)") }
    static var green: String { fg(78) }     // charging (input)
    static var blue: String { fg(75) }      // output
    static var standby: String { fg(65) }   // standby charger
    static var gray: String { fg(242) }
    static var orange: String { fg(215) }   // battery discharging
}

// MARK: - String width (CJK = 2 cells, ANSI codes = 0)

func displayWidth(_ s: String) -> Int {
    var w = 0, inEsc = false
    for u in s.unicodeScalars {
        let v = u.value
        if inEsc { if (0x40...0x7E).contains(v) && u != "[" { inEsc = false }; continue }
        if v == 0x1B { inEsc = true; continue }
        if (0x300...0x36F).contains(v) || v == 0x200B { continue }
        let wide = (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFF60).contains(v) || (0x1F300...0x1FAFF).contains(v)
        w += wide ? 2 : 1
    }
    return w
}

func pad(_ s: String, _ width: Int) -> String { s + String(repeating: " ", count: max(0, width - displayWidth(s))) }

/// Left/right align to fill `width` cells
func lr(_ l: String, _ r: String, _ width: Int) -> String {
    l + String(repeating: " ", count: max(1, width - displayWidth(l) - displayWidth(r))) + r
}

func bar(_ ratio: Double, _ width: Int, _ color: String) -> String {
    guard width > 0 else { return "" }
    let eighths = ["", "▏", "▎", "▍", "▌", "▋", "▊", "▉"]
    let total = max(0, min(1, ratio)) * Double(width)
    let full = Int(total)
    let part = full < width ? eighths[Int((total - Double(full)) * 8)] : ""
    let used = full + (part.isEmpty ? 0 : 1)
    return color + String(repeating: "█", count: full) + part + C.reset
        + C.gray + String(repeating: "░", count: width - used) + C.reset
}

func hm(_ m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }

// MARK: - Box

func box(title: String, tag: String = "", shortTag: String = "", color: String, width: Int, body: [String]) -> [String] {
    let inner = width - 4
    let left = "╭─ "
    var right = tag.isEmpty ? "─╮" : " \(tag) \(color)─╮"
    // tag doesn't fit in the top border → fall back to the short (icon-only) tag
    if !shortTag.isEmpty && displayWidth(left) + displayWidth(title) + 2 + displayWidth(right) > width {
        right = " \(shortTag) \(color)─╮"
    }
    let dashes = max(1, width - displayWidth(left) - displayWidth(title) - 1 - displayWidth(right))
    var lines = [color + left + C.reset + C.bold + title + C.reset + " " + color
                 + String(repeating: "─", count: dashes) + right + C.reset]
    for l in body { lines.append(color + "│" + C.reset + " " + pad(l, inner) + " " + color + "│" + C.reset) }
    lines.append(color + "╰" + String(repeating: "─", count: width - 2) + "╯" + C.reset)
    return lines
}

// MARK: - Port cards

/// Small card (four fit in one row of a default 80×24 terminal; 6 lines tall)
func smallCard(_ p: PortInfo, width: Int) -> [String] {
    let inner = width - 4
    let color: String, icon: String, role: String
    switch p.role {
    case .input:   color = C.green;   icon = "▼"; role = "Input"
    case .output:  color = C.blue;    icon = "▲"; role = "Output"
    case .standby: color = C.standby; icon = "■"; role = "Standby"
    case .idle:    color = C.gray;    icon = "·"; role = ""
    }
    let none = C.gray + "—" + C.reset

    let top: String = {
        let left = "╭─ "
        let right = " \(icon) ─╮"
        let dashes = max(1, width - displayWidth(left) - displayWidth(p.name) - 1 - displayWidth(right))
        return color + left + C.reset + C.bold + p.name + C.reset + " " + color
            + String(repeating: "─", count: dashes) + right + C.reset
    }()

    let body: [String]
    if p.role == .idle {
        body = [lr(none, C.gray + "Not connected" + C.reset, inner), bar(0, inner, color), "", ""]
    } else {
        let w = p.watts ?? 0
        let watts = color + C.bold + String(format: "%.2f", w) + C.reset + color + " W" + C.reset
        let pct = p.maxWatts > 0 ? C.dim + String(format: "%.0f%%", w / p.maxWatts * 100) + C.reset : ""
        let v = p.volts > 0 ? String(format: "%.2f V", p.volts) : none
        let a = p.amps.map { String(format: "%.3f A", $0) } ?? none
        let mx = p.maxWatts > 0 ? C.dim + "Max " + C.reset + String(format: "%.0f W", p.maxWatts) : C.dim + "Max " + C.reset + none
        body = [
            lr(watts, color + role + C.reset, inner),
            bar(p.maxWatts > 0 ? w / p.maxWatts : 0, inner, color),
            lr(v, a, inner),
            lr(mx, pct, inner),
        ]
    }
    var lines = [top]
    for l in body { lines.append(color + "│" + C.reset + " " + pad(l, inner) + " " + color + "│" + C.reset) }
    lines.append(color + "╰" + String(repeating: "─", count: width - 2) + "╯" + C.reset)
    return lines
}

func portCard(_ p: PortInfo, width: Int) -> [String] {
    let inner = width - 4
    let color: String, tag: String
    switch p.role {
    case .input:   color = C.green;   tag = C.green + C.bold + "▼ Input" + C.reset
    case .output:  color = C.blue;    tag = C.blue + C.bold + "▲ Output" + C.reset
    case .standby: color = C.standby; tag = C.standby + "■ Standby" + C.reset
    case .idle:    color = C.gray;    tag = C.gray + "· Not connected" + C.reset
    }

    let watts: String
    var pct = ""
    if p.role == .idle {
        watts = C.gray + "—" + C.reset
    } else {
        let w = p.watts ?? 0
        watts = color + C.bold + String(format: "%.2f", w) + C.reset + color + " W" + C.reset
        if p.maxWatts > 0 { pct = C.dim + String(format: "%.0f%%", w / p.maxWatts * 100) + C.reset }
    }

    func kv(_ k: String, _ v: String) -> String { lr(C.dim + k + C.reset, v, inner) }
    let ratio = p.maxWatts > 0 ? (p.watts ?? 0) / p.maxWatts : 0

    let body = [
        "",
        lr(watts, pct, inner),
        bar(ratio, inner, color),
        "",
        kv("Voltage", p.volts > 0 ? String(format: "%.2f V", p.volts) : C.gray + "—" + C.reset),
        kv("Current", p.amps.map { String(format: "%.3f A", $0) } ?? C.gray + "—" + C.reset),
        kv("Max", p.maxWatts > 0 ? String(format: "%.0f W", p.maxWatts) : C.gray + "—" + C.reset),
    ]
    let shortTag = String(tag.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression).prefix(1))
    return box(title: p.name, tag: tag, shortTag: color + shortTag + C.reset, color: color, width: width, body: body)
}

// MARK: - Total card

func summaryCard(_ s: PowerSnapshot, width: Int, tight: Bool = false) -> [String] {
    let inner = width - 4
    let net = s.netPortWatts
    let netColor = net >= 0 ? C.green : C.blue
    let netText = netColor + C.bold + String(format: "%+.2f W", net) + C.reset + C.dim + "  in − out" + C.reset
    let sys = C.dim + "System " + C.reset + String(format: "%.2f W", s.systemWatts)

    let bw = s.batteryWatts
    let batColor = bw >= 0 ? C.green : C.orange
    let batState = bw > 0.05 ? "charging" : (bw < -0.05 ? "draining" : "idle")
    let pctText = s.batteryPercent.map { "\($0)%" } ?? "—"
    let batLeft = C.dim + "Battery " + C.reset + C.bold + pad(pctText, 4) + C.reset + " "
    let batRight = " " + batColor + String(format: "%+.2f W", bw) + C.reset + C.dim + " " + batState + C.reset
    let barW = inner - displayWidth(batLeft) - displayWidth(batRight)
    let batLine = batLeft + bar(Double(s.batteryPercent ?? 0) / 100, barW, batColor) + batRight

    let calc = C.gray + (tight ? "calc…" : "calculating") + C.reset
    let empty = C.dim + "Empty in " + C.reset + (s.minutesToEmpty.map(hm) ?? calc)
    var full = ""
    if let m = s.minutesToFull {
        full = C.dim + "Full in " + C.reset + C.green + (s.fullIsEstimate ? "~" : "") + hm(m) + C.reset
    } else if s.chargeTooLow {
        full = C.orange + (tight ? "Charger too weak" : "Charger too weak — won't reach full") + C.reset
    } else if s.isCharging {
        full = C.dim + "Full in " + C.reset + calc
    }

    let body = tight
        ? [lr(netText, sys, inner), batLine, lr(empty, full, inner)]
        : ["", lr(netText, sys, inner), "", batLine, lr(empty, full, inner), ""]
    return box(title: "Total", color: C.gray, width: width, body: body)
}

// MARK: - Screen layout

func model() -> String {
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    var buf = [CChar](repeating: 0, count: size)
    sysctlbyname("hw.model", &buf, &size, nil, 0)
    return String(cString: buf)
}
let modelName = model()

/// Cut to width and append … (keeps ANSI codes)
func truncate(_ s: String, _ width: Int) -> String {
    guard width > 0 else { return "" }
    if displayWidth(s) <= width { return s }
    var out = "", w = 0, inEsc = false
    for ch in s {
        let str = String(ch)
        if inEsc || ch == "\u{1B}" {
            out += str
            if ch == "\u{1B}" { inEsc = true } else if let v = ch.unicodeScalars.first?.value, (0x40...0x7E).contains(v), ch != "[" { inEsc = false }
            continue
        }
        let cw = displayWidth(str)
        if w + cw > width - 1 { break }
        out += str
        w += cw
    }
    return out + C.reset + "…"
}

/// Pack parts onto as few lines as fit within width
func pack(_ parts: [String], _ width: Int, sep: String = "   ") -> [String] {
    var lines: [String] = [], cur = ""
    for p in parts where !p.isEmpty {
        if cur.isEmpty { cur = p }
        else if displayWidth(cur) + displayWidth(sep) + displayWidth(p) <= width { cur += sep + p }
        else { lines.append(cur); cur = p }
    }
    if !cur.isEmpty { lines.append(cur) }
    return lines
}

func header(_ width: Int, interactive: Bool) -> [String] {
    let title = C.bold + "powrport" + C.reset + C.dim + " · " + modelName + C.reset
    let legend = C.green + "■" + C.reset + C.dim + " in " + C.reset + C.blue + "■" + C.reset + C.dim + " out"
        + (interactive ? "  q quit" : "") + C.reset
    if displayWidth(title) + 2 + displayWidth(legend) <= width { return [lr(title, legend, width)] }
    return [title]
}

/// Card layout (when there is room)
func cardFrame(_ s: PowerSnapshot, cols: Int, interactive: Bool, small: Bool) -> [String]? {
    let gap = 1
    let (minCard, maxCard) = small ? (19, 26) : (28, 36)
    let n = s.ports.count
    guard cols >= minCard, n > 0 else { return nil }
    let perRow = max(1, min(n, (cols + gap) / (minCard + gap)))
    let cardW = min(maxCard, (cols - gap * (perRow - 1)) / perRow)
    let totalW = cardW * perRow + gap * (perRow - 1)

    var out = header(totalW, interactive: interactive)
    out.append("")
    var i = 0
    while i < n {
        let row = s.ports[i..<min(n, i + perRow)].map { small ? smallCard($0, width: cardW) : portCard($0, width: cardW) }
        for line in 0..<row[0].count {
            out.append(row.map { $0[line] }.joined(separator: String(repeating: " ", count: gap)))
        }
        i += perRow
    }
    out.append(contentsOf: summaryCard(s, width: totalW, tight: small))
    return out
}

/// Compact layout (narrow or short screens): one line per port + a few summary lines
func compactFrame(_ s: PowerSnapshot, cols: Int, interactive: Bool) -> [String] {
    var out = header(cols, interactive: interactive)
    let nameW = s.ports.map { displayWidth($0.name) }.max() ?? 0

    for p in s.ports {
        let color: String, icon: String
        switch p.role {
        case .input:   color = C.green;   icon = "▼"
        case .output:  color = C.blue;    icon = "▲"
        case .standby: color = C.standby; icon = "■"
        case .idle:    color = C.gray;    icon = "·"
        }
        let head = color + icon + C.reset + " " + pad(p.name, nameW)
        if p.role == .idle { out.append(head + "  " + C.gray + "—" + C.reset); continue }
        // priority: power > voltage > current > max; drop from the end when too narrow
        var fields = [color + C.bold + String(format: "%7.2f W", p.watts ?? 0) + C.reset]
        if p.volts > 0 { fields.append(String(format: "%6.2f V", p.volts)) }
        if let a = p.amps { fields.append(String(format: "%6.3f A", a)) }
        if p.maxWatts > 0 { fields.append(C.dim + String(format: "/%.0f W", p.maxWatts) + C.reset) }
        while fields.count > 1 && displayWidth(head + "  " + fields.joined(separator: "  ")) > cols { fields.removeLast() }
        out.append(head + "  " + fields.joined(separator: "  "))
    }

    let net = s.netPortWatts
    let bw = s.batteryWatts
    var parts = [
        C.dim + "Total " + C.reset + (net >= 0 ? C.green : C.blue) + C.bold + String(format: "%+.2f W", net) + C.reset,
        C.dim + "Battery " + C.reset + (s.batteryPercent.map { "\($0)% " } ?? "")
            + (bw >= 0 ? C.green : C.orange) + String(format: "%+.2f W", bw) + C.reset,
        C.dim + "System " + C.reset + String(format: "%.2f W", s.systemWatts),
        C.dim + "Empty in " + C.reset + (s.minutesToEmpty.map(hm) ?? C.gray + "calc…" + C.reset),
    ]
    if let m = s.minutesToFull {
        parts.append(C.dim + "Full in " + C.reset + C.green + (s.fullIsEstimate ? "~" : "") + hm(m) + C.reset)
    } else if s.chargeTooLow {
        parts.append(C.orange + "Charger too weak" + C.reset)
    }
    out.append(contentsOf: pack(parts, cols))
    return out
}

/// Pick the layout that fits the screen; cut anything that still overflows
func frame(_ s: PowerSnapshot, cols: Int, rows: Int = .max, interactive: Bool) -> [String] {
    var lines: [String]
    if let big = cardFrame(s, cols: cols, interactive: interactive, small: false), big.count <= rows {
        lines = big
    } else if let small = cardFrame(s, cols: cols, interactive: interactive, small: true), small.count <= rows {
        lines = small
    } else {
        lines = compactFrame(s, cols: cols, interactive: interactive)
    }
    if lines.count > rows { lines = Array(lines.prefix(max(0, rows))) }
    return lines.map { truncate($0, cols) }
}

// MARK: - Terminal control

nonisolated(unsafe) var savedTermios = termios()
nonisolated(unsafe) var termActive = false

func write(_ s: String) { fputs(s, stdout); fflush(stdout) }

func enterScreen() {
    tcgetattr(STDIN_FILENO, &savedTermios)
    var raw = savedTermios
    raw.c_lflag &= ~tcflag_t(ECHO | ICANON)
    tcsetattr(STDIN_FILENO, TCSANOW, &raw)
    write("\u{1B}[?1049h\u{1B}[?25l\u{1B}[2J")
    termActive = true
}

func leaveScreen() {
    guard termActive else { return }
    write("\u{1B}[?25h\u{1B}[?1049l")
    tcsetattr(STDIN_FILENO, TCSANOW, &savedTermios)
    termActive = false
}

func terminalSize() -> (cols: Int, rows: Int) {
    var w = winsize()
    guard ioctl(STDOUT_FILENO, TIOCGWINSZ, &w) == 0, w.ws_col > 0 else { return (120, .max) }
    return (Int(w.ws_col), Int(w.ws_row))
}

// MARK: - Main

let args = Set(CommandLine.arguments.dropFirst())
if args.contains("-h") || args.contains("--help") {
    print("""
    powr — per-port power monitor for Mac (SMC sensors)

      powr          live dashboard (q / Ctrl-C to quit)
      powr --once   print current values once
      powr --json   print current values as JSON
    """)
    exit(0)
}

guard let smc = SMC() else {
    fputs("powr: cannot open AppleSMC\n", stderr)
    exit(1)
}

if args.contains("--json") {
    let s = PowerReader.read(smc)
    func role(_ r: PortRole) -> String {
        switch r { case .input: "input"; case .output: "output"; case .standby: "standby"; case .idle: "idle" }
    }
    let obj: [String: Any] = [
        "ports": s.ports.map { p -> [String: Any] in
            ["name": p.name, "role": role(p.role), "watts": p.watts ?? NSNull(), "volts": p.volts,
             "amps": p.amps ?? NSNull(), "maxWatts": p.maxWatts]
        },
        "netWatts": s.netPortWatts,
        "systemWatts": s.systemWatts,
        "battery": [
            "percent": s.batteryPercent ?? NSNull(), "watts": s.batteryWatts, "charging": s.isCharging,
            "minutesToEmpty": s.minutesToEmpty ?? NSNull(), "minutesToFull": s.minutesToFull ?? NSNull(),
            "minutesToFullIsEstimate": s.fullIsEstimate,
        ] as [String: Any],
    ]
    let data = try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    print(String(data: data, encoding: .utf8)!)
    exit(0)
}

if args.contains("--once") || isatty(STDOUT_FILENO) != 1 {
    print(frame(PowerReader.read(smc), cols: terminalSize().cols, interactive: false).joined(separator: "\n"))
    exit(0)
}

// Live dashboard: read without sleeping; redraw only when values or window size change
signal(SIGINT) { _ in leaveScreen(); exit(0) }
signal(SIGTERM) { _ in leaveScreen(); exit(0) }
enterScreen()
atexit { leaveScreen() }

Thread.detachNewThread {
    var c: UInt8 = 0
    while read(STDIN_FILENO, &c, 1) == 1 {
        if c == UInt8(ascii: "q") || c == UInt8(ascii: "Q") || c == 0x1B { leaveScreen(); exit(0) }
    }
}

var last: PowerSnapshot?
var lastSize = (cols: 0, rows: 0)
while true {
    // drain temporaries each pass; this loop never returns to a run loop
    autoreleasepool {
        let s = PowerReader.read(smc)
        let size = terminalSize()
        if s != last || size != lastSize {
            // no newline after the last line, so up to `rows` lines fit without scrolling
            let lines = frame(s, cols: size.cols, rows: size.rows, interactive: true)
            write("\u{1B}[H" + lines.map { $0 + "\u{1B}[K" }.joined(separator: "\n") + "\u{1B}[J")
            last = s
            lastSize = size
        }
    }
}
