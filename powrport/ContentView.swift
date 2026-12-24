import SwiftUI

private let inColor = Color.green   // charging (input)
private let outColor = Color.blue   // output

struct ContentView: View {
    @StateObject private var reader = PowerReader()

    var body: some View {
        let s = reader.snapshot
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                ForEach(s.ports) { PortCard(port: $0) }
            }
            TotalCard(snapshot: s)
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 380)
        .onAppear { reader.start() }
    }
}

struct PortCard: View {
    let port: PortInfo

    private var color: Color {
        switch port.role {
        case .input: return inColor
        case .output: return outColor
        case .standby: return inColor.opacity(0.5)
        case .idle: return .gray
        }
    }
    private var label: String {
        switch port.role {
        case .input: return "Input"
        case .output: return "Output"
        case .standby: return "Standby"
        case .idle: return "Not connected"
        }
    }
    private var arrow: String {
        switch port.role {
        case .input: return "arrow.down.circle.fill"
        case .output: return "arrow.up.circle.fill"
        case .standby: return "pause.circle"
        case .idle: return "minus.circle"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(port.name).font(.headline)
                Spacer()
                Label(label, systemImage: arrow)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
            }

            Text(port.role == .idle ? "—" : port.watts.map { String(format: "%.2f W", $0) } ?? "— W")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
                .frame(height: 40, alignment: .leading)

            ProgressView(value: min(port.watts ?? 0, max(port.maxWatts, 1)), total: max(port.maxWatts, 1))
                .tint(color)
                .opacity(port.role == .idle ? 0.3 : 1)

            Divider()
            row("Voltage", port.volts > 0 ? String(format: "%.2f V", port.volts) : "—")
            row("Current", port.amps.map { String(format: "%.3f A", $0) } ?? "—")
            row("Max", port.maxWatts > 0 ? String(format: "%.0f W", port.maxWatts) : "—")
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(color.opacity(port.role == .idle ? 0.05 : 0.12), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(color.opacity(0.35)))
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }
            .font(.callout)
    }
}

struct TotalCard: View {
    let snapshot: PowerSnapshot

    private func signed(_ w: Double) -> String { String(format: "%+.2f W", w) }

    private func hm(_ m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }

    private var emptyText: String {
        snapshot.minutesToEmpty.map { "Empty in \(hm($0))" } ?? "Empty in: calculating"
    }

    private var fullText: String? {
        let s = snapshot
        if let m = s.minutesToFull { return "Full in " + (s.fullIsEstimate ? "~" : "") + hm(m) }
        if s.chargeTooLow { return "Charger too weak — won't reach full" }
        return s.isCharging ? "Full in: calculating" : nil
    }

    var body: some View {
        let net = snapshot.netPortWatts
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Total").font(.headline)
                Text("in − out").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(signed(net))
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(net >= 0 ? inColor : outColor)
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("System \(String(format: "%.2f W", snapshot.systemWatts))").monospacedDigit()
                Text("Battery \(signed(snapshot.batteryWatts))").monospacedDigit()
                if let p = snapshot.batteryPercent { Text("\(p)%").foregroundStyle(.secondary) }
                Text(emptyText).foregroundStyle(.secondary)
                if let f = fullText { Text(f).foregroundStyle(.secondary) }
            }
            .font(.callout)
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }
}

#Preview { ContentView() }
