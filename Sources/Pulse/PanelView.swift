import AppKit
import PulseCore
import SwiftUI

private enum Layout {
    static let width: CGFloat = 400
    static let padding: CGFloat = 14
    static let sectionSpacing: CGFloat = 12
    static let barHeight: CGFloat = 8
    static let coreColumns = 2
    static let iconSize: CGFloat = 20
    static let rowHeight: CGFloat = 24
    static let coreLabelWidth: CGFloat = 18
    static let percentWidth: CGFloat = 38
    static let valueWidth: CGFloat = 64
}

@MainActor
private final class IconCache {
    static let shared = IconCache()
    private let cache = NSCache<NSString, NSImage>()

    func icon(for path: String) -> NSImage {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let image = path.hasPrefix("/")
            ? NSWorkspace.shared.icon(forFile: path)
            : NSWorkspace.shared.icon(for: .unixExecutable)
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}

struct PanelView: View {
    @ObservedObject var model: MonitorModel
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
            header
            coreGrid
            memory
            Divider()
            topApps
            Divider()
            keepAwake
            footer
        }
        .padding(Layout.padding)
        .frame(width: Layout.width)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("CPU")
                .font(.headline)
            Text(Formatting.percent(model.system?.totalCPU ?? 0))
                .font(.title2.weight(.semibold).monospacedDigit())
            if let temperature = model.temperature {
                Text(Formatting.temperature(celsius: temperature, scale: model.temperatureScale))
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Hottest CPU core")
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("Load  \(Formatting.loadAverage(model.system?.loadAverage ?? []))")
                Text("Uptime  \(Formatting.uptime(model.system?.uptime ?? 0))")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var coreGrid: some View {
        let cores = model.system?.cores ?? []
        let rows = Int((Double(cores.count) / Double(Layout.coreColumns)).rounded(.up))
        return Grid(horizontalSpacing: 14, verticalSpacing: 5) {
            ForEach(0..<rows, id: \.self) { row in
                GridRow {
                    ForEach(0..<Layout.coreColumns, id: \.self) { column in
                        let index = column * rows + row
                        if index < cores.count {
                            CoreRow(index: index, load: cores[index])
                        } else {
                            Color.clear.frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private var memory: some View {
        let info = model.system?.memory
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Memory").font(.headline)
                Spacer()
                if let info {
                    Text("\(Formatting.gigabytes(info.usedBytes)) / \(Formatting.gigabytes(info.totalBytes)) GB")
                        .font(.callout.monospacedDigit())
                }
            }
            LoadBar(segments: [(info?.usedFraction ?? 0, .blue)])
            HStack {
                if let info {
                    Text("Swap  \(Formatting.bytes(info.swapUsedBytes)) / \(Formatting.bytes(info.swapTotalBytes))")
                }
                Spacer()
                if let count = model.processes?.processCount {
                    Text("Processes  \(count)")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var topApps: some View {
        let apps = model.sort == .cpu ? model.processes?.topByCPU : model.processes?.topByMemory
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Top \(AppGrouping.topCount)").font(.headline)
                Spacer()
                Picker("Sort by", selection: $model.sort) {
                    ForEach(SortKey.allCases) { key in
                        Text(key.title).tag(key)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            ForEach(0..<AppGrouping.topCount, id: \.self) { index in
                if let apps, index < apps.count {
                    AppRow(app: apps[index], sort: model.sort)
                } else {
                    Text(apps == nil && index == 0 ? "Measuring…" : " ")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: Layout.rowHeight, alignment: .leading)
                }
            }
        }
    }

    private var keepAwake: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Keep Awake").font(.headline)
                Spacer()
                Text(keepAwakeStatus)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Picker("Keep Awake", selection: Binding(
                get: { model.keepAwake.choice },
                set: { model.selectKeepAwake($0) }
            )) {
                ForEach(KeepAwakeChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Toggle("Let the display sleep", isOn: Binding(
                get: { model.allowDisplaySleep },
                set: { model.setAllowDisplaySleep($0) }
            ))
            .toggleStyle(.checkbox)
            .font(.callout)
        }
    }

    private var keepAwakeStatus: String {
        switch model.keepAwake.mode {
        case .off:
            return "Mac sleeps as usual"
        case .forever:
            return "Stays awake until turned off"
        case .until:
            let left = model.keepAwake.mode.remaining(at: Date()) ?? 0
            return "Stays awake for \(Formatting.uptime(left))"
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem = model.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Temperature in menu bar", isOn: Binding(
                get: { model.temperatureInMenuBar },
                set: { model.setTemperatureInMenuBar($0) }
            ))
            .toggleStyle(.checkbox)
            .font(.callout)
            .disabled(!model.temperatureAvailable)
            .help(
                model.temperatureAvailable
                    ? "Show the CPU temperature next to the load"
                    : "This Mac gives no CPU temperature reading"
            )
            HStack {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                .toggleStyle(.checkbox)
                Spacer()
                Button {
                    model.pinned.toggle()
                } label: {
                    Image(systemName: model.pinned ? "pin.fill" : "pin")
                }
                .help(model.pinned ? "Unpin window" : "Pin window")
                Button("Quit", action: onQuit)
            }
            .font(.callout)
        }
    }
}

private struct CoreRow: View {
    let index: Int
    let load: CoreLoad

    var body: some View {
        HStack(spacing: 6) {
            Text("\(index)")
                .foregroundStyle(.secondary)
                .frame(width: Layout.coreLabelWidth, alignment: .trailing)
            LoadBar(segments: [(load.user, .green), (load.system, .red)])
            Text(Formatting.percent(load.total))
                .frame(width: Layout.percentWidth, alignment: .trailing)
        }
        .font(.caption.monospacedDigit())
    }
}

private struct AppRow: View {
    let app: AppLoad
    let sort: SortKey

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: IconCache.shared.icon(for: app.iconPath))
                .resizable()
                .frame(width: Layout.iconSize, height: Layout.iconSize)
            Text(app.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if app.processCount > 1 {
                Text("×\(app.processCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Text(String(format: "%.1f%%", app.cpuPercent))
                .fontWeight(sort == .cpu ? .semibold : .regular)
                .frame(width: Layout.valueWidth, alignment: .trailing)
            Text(Formatting.bytes(app.memoryBytes))
                .fontWeight(sort == .memory ? .semibold : .regular)
                .frame(width: Layout.valueWidth, alignment: .trailing)
        }
        .font(.callout.monospacedDigit())
        .frame(height: Layout.rowHeight)
    }
}

/// Horizontal bar filled left to right by coloured segments, each a fraction 0...1 of the width.
private struct LoadBar: View {
    let segments: [(fraction: Double, color: Color)]

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    segment.color
                        .frame(width: proxy.size.width * max(0, min(1, segment.fraction)))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: Layout.barHeight)
        .background(Color.primary.opacity(0.12))
        .clipShape(Capsule())
    }
}
