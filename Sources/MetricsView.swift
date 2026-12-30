import SwiftUI
import AppKit

enum MenuAction {
    case start, stop, restart, settings, quit, togglePin, dismissSetupTip, update,
         updateApp
    /// Open the window with the finished requests from the server's log.
    case requests
    /// Open the window with the app's and the server's logs.
    case logs
    /// Pick the served model from the flyout's Model menu.
    case switchModel(String)
    /// Pick the Energy mode from the flyout's Energy mode menu: applied
    /// live by the server, and persisted so a restart keeps it.
    case setEnergyMode(Int)
    /// Ask the server to release the model weights from memory now.
    case releaseMemory
    /// Share the benchmark image: onto the clipboard, into a file, or
    /// open in the default image viewer.
    case copyBenchmark, saveBenchmark, openBenchmark
    /// Run the benchmark for the chosen duration (seconds): the three
    /// fixed requests repeat until it elapses, and the aggregate figures
    /// go on the share card, so two cards compare.
    case runBenchmark(Int)
    /// Pick the Loop adapter from the flyout's Loop adapter menu; the
    /// server restarts with it. `nil`'s choice (Off) clears the flag.
    case setLoopAdapter(SettingsModel.LoopAdapterChoice)
    /// Pick the Thinking budget from the flyout's Thinking budget menu;
    /// the server restarts with it. `.noCap` clears the flag.
    case setThinkingBudget(SettingsModel.ThinkingBudgetChoice)
}

struct MetricsView: View {
    @ObservedObject var store: MetricsStore
    let config: SplashConfig
    /// The app's settings form: the Model menu reads its scanned model
    /// choices and sizes from it (same instance the Settings window binds
    /// to, so both stay in step).
    @ObservedObject var settings: SettingsModel
    /// When set, the body scrolls and the whole view is this height.
    var maxHeight: CGFloat? = nil
    let onAction: (MenuAction) -> Void
    /// Right-clicking a gauge opens its color panel (the system
    /// NSColorPanel): the app applies and persists the pick.
    var onOpenGaugeColorPanel: ((String) -> Void)? = nil

    private let controlBarHeight: CGFloat = 42

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let maxHeight {
                    ScrollView { content }
                        .frame(height: maxHeight - controlBarHeight)
                } else {
                    content
                }
            }
            .frame(width: 320)

            controls
                .frame(width: 320)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        .preferredColorScheme(config.theme.colorScheme)
    }

    private var content: some View {
        VStack(spacing: 10) {
            header
                // Pinned, the top strip (header plus the margin above it) is
                // the drag handle; it shows an open hand.
                .background(
                    WindowDragArea(enabled: store.panelPinned)
                        .padding(EdgeInsets(top: -12, leading: -12, bottom: -5, trailing: -12))
                )
            if store.showSetupTip, !store.effectiveRunning, !store.isStartingUp {
                setupTipCard
            }
            if store.isStartingUp {
                startupCard
            } else if case .crashed(let info) = store.state {
                // The child died but a splash we didn't start is serving
                // the port (it hit "address in use"): informational card,
                // not the red crash card — the server on the port is up.
                if store.endpointAlive {
                    externalServerCard(info)
                } else if store.portOccupiedByOther {
                    portOccupiedCard(info)
                } else {
                    crashCard(info)
                }
            }
            if store.apiKeyMismatch {
                // The port answered 401: a splash behind an API key the
                // app doesn't have, or has wrong. Above the other cards —
                // it explains every failure mode below it.
                apiKeyMismatchCard
            }
            if store.serverHiddenFromSplashUI, !store.serverHiddenFromSplashUISeen {
                hiddenFromSplashUICard
            }
            if let err = store.benchmarkError {
                benchmarkErrorCard(err)
            }
            if let notice = store.benchmarkNotice {
                benchmarkNoticeCard(notice)
            }
            if store.effectiveRunning, let warn = engineWarning {
                warningCard(warn)
            } else if store.effectiveRunning, store.requestStuck {
                // The engine card already explains a hang caused by a
                // Metal failure or a restarting engine; the stuck card is
                // the "no obvious cause" one.
                warningCard(stuckCard)
            }
            if store.updateAvailable {
                updateCard
            }
            if store.appUpdateAvailable {
                appUpdateCard
            }
            // Shown is the Settings toggle (off = not in the flyout at all);
            // expanded is the chevron state of a shown section.
            if config.gaugesShown {
                sectionHeader("GAUGES", expanded: store.gaugesExpanded,
                              help: "Hide or show the gauge row — the speed rings and the GPU/CPU/RAM bars. Your choice is remembered between launches.") {
                    store.gaugesExpanded.toggle()
                }
                if store.gaugesExpanded {
                    gauges
                }
            }
            if store.lowPowerMode {
                lowPowerLine
            }
            if config.graphShown {
                sectionHeader("GRAPH", expanded: store.graphExpanded,
                              help: "Hide or show the metric graph. Your choice is remembered between launches.") {
                    store.graphExpanded.toggle()
                }
                if store.graphExpanded {
                    graphSection
                }
            }
            // Log-derived; an adopted (external) server has no log for the
            // app to parse, and /status carries no per-request record —
            // show the section only once a request has actually finished.
            if store.last != nil, config.lastRequestShown {
                sectionHeader("LAST REQUEST", expanded: store.lastRequestExpanded,
                              help: "Hide or show the last request section — figures for the most recently finished request, from splash's Done log line. Your choice is remembered between launches.") {
                    store.lastRequestExpanded.toggle()
                }
                if store.lastRequestExpanded {
                    lastRequest
                }
            }
            if config.loadShown {
                sectionHeader("LOAD", expanded: store.loadExpanded,
                              help: "Hide or show the load section — server-wide totals and averages since splash started. Your choice is remembered between launches.") {
                    store.loadExpanded.toggle()
                }
                if store.loadExpanded {
                    load
                }
            }
            if config.todayShown {
                sectionHeader("TODAY", expanded: store.todayExpanded,
                              help: "Hide or show the today section — aggregates since midnight for today's requests, persisted across server restarts. Your choice is remembered between launches.") {
                    store.todayExpanded.toggle()
                }
                if store.todayExpanded {
                    todayStats
                }
            }
            // The model and the controls that change how the server runs,
            // apart from the server's own read-outs below.
            if config.quickSettingsShown {
                sectionHeader("QUICK SETTINGS", expanded: store.quickSettingsExpanded,
                              help: "Hide or show the quick settings section — the model and the controls that change how the server runs. Your choice is remembered between launches.") {
                    store.quickSettingsExpanded.toggle()
                }
                if store.quickSettingsExpanded {
                    quickSettings
                }
            }
            if config.serverShown {
                sectionHeader("SERVER", expanded: store.serverExpanded,
                              help: "Hide or show the server section — what splash is serving and where. Your choice is remembered between launches.") {
                    store.serverExpanded.toggle()
                }
                if store.serverExpanded {
                    serverInfo
                }
            }
        }
        .padding(12)
    }

    /// The poll interval as text, e.g. "2 s" or "500 ms".
    private var refreshText: String {
        let v = config.refreshInterval
        return v < 1 ? "\(Int(v * 1000)) ms" : "\(Fmt.double(v, v == v.rounded() ? 0 : 1)) s"
    }

    // MARK: - Graph tabs

    /// The flyout graph's tabs: one sparkline per metric.
    private enum GraphTab: String, CaseIterable {
        case decode, prefill, cache, gpu, cpu, ram, ttft, itl

        var title: LocalizedStringKey {
            switch self {
            case .decode: return "Decode"
            case .prefill: return "Prefill"
            case .cache: return "Cache"
            case .gpu: return "GPU"
            case .cpu: return "CPU"
            case .ram: return "RAM"
            case .ttft: return "TTFT"
            case .itl: return "ITL"
            }
        }
    }

    /// Remembers the selected tab across flyout opens (the flyout view is
    /// rebuilt each time it opens).
    private final class GraphTabSelection: ObservableObject {
        static let shared = GraphTabSelection()
        @Published var tab: GraphTab = .decode
    }

    @ObservedObject private var graphTab = GraphTabSelection.shared

    /// The graph tab strip: one row while it fits the flyout's width,
    /// wrapping onto a second row when a locale's tab titles (e.g.
    /// Polish "Pamięć podręczna") make the eight tabs too wide for one.
    struct TabStripLayout: Layout {
        static let itemSpacing: CGFloat = 12
        static let rowSpacing: CGFloat = 6

        /// Greedy row breaks for `widths` within `available`: consecutive
        /// items fill a row while `rowWidth + spacing + next <= available`,
        /// otherwise a new row starts. An item wider than `available`
        /// sits alone on its row. Order is always preserved.
        static func rows(widths: [CGFloat], available: CGFloat,
                         spacing: CGFloat) -> [Range<Int>] {
            guard let first = widths.first else { return [] }
            var result: [Range<Int>] = []
            var start = 0
            var rowWidth = first
            for index in widths.indices.dropFirst() {
                if rowWidth + spacing + widths[index] <= available {
                    rowWidth += spacing + widths[index]
                } else {
                    result.append(start..<index)
                    start = index
                    rowWidth = widths[index]
                }
            }
            result.append(start..<widths.count)
            return result
        }

        /// One top-left origin per item, in item order. `x` resets to
        /// `rect.minX` at the start of every row; each row's `y` is the
        /// previous row's `y` plus the previous row's tallest height
        /// plus `rowSpacing`.
        static func origins(sizes: [CGSize], rows: [Range<Int>],
                            itemSpacing: CGFloat, rowSpacing: CGFloat,
                            in rect: CGRect) -> [CGPoint] {
            var result: [CGPoint] = []
            result.reserveCapacity(sizes.count)
            var y = rect.minY
            for range in rows {
                var x = rect.minX
                var rowHeight: CGFloat = 0
                for index in range {
                    result.append(CGPoint(x: x, y: y))
                    x += sizes[index].width + itemSpacing
                    rowHeight = max(rowHeight, sizes[index].height)
                }
                y += rowHeight + rowSpacing
            }
            return result
        }

        private func sizes(in subviews: LayoutSubviews) -> [CGSize] {
            subviews.map { $0.sizeThatFits(.unspecified) }
        }

        private func idealWidth(_ widths: [CGFloat]) -> CGFloat {
            guard !widths.isEmpty else { return 0 }
            return widths.reduce(0, +) + Self.itemSpacing * CGFloat(widths.count - 1)
        }

        private func rowRanges(widths: [CGFloat], proposal: ProposedViewSize) -> [Range<Int>] {
            Self.rows(widths: widths,
                      available: proposal.width ?? idealWidth(widths),
                      spacing: Self.itemSpacing)
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews,
                          cache: inout ()) -> CGSize {
            let sizes = self.sizes(in: subviews)
            guard !sizes.isEmpty else { return .zero }
            let ranges = rowRanges(widths: sizes.map(\.width), proposal: proposal)
            var width: CGFloat = 0
            var height: CGFloat = 0
            for range in ranges {
                var rowWidth: CGFloat = 0
                var rowHeight: CGFloat = 0
                for index in range {
                    rowWidth += sizes[index].width
                    rowHeight = max(rowHeight, sizes[index].height)
                }
                rowWidth += Self.itemSpacing * CGFloat(max(0, range.count - 1))
                width = max(width, rowWidth)
                height += rowHeight
            }
            height += Self.rowSpacing * CGFloat(max(0, ranges.count - 1))
            return CGSize(width: width, height: height)
        }

        func placeSubviews(in rect: CGRect, proposal: ProposedViewSize,
                           subviews: LayoutSubviews, cache: inout ()) {
            let sizes = self.sizes(in: subviews)
            let ranges = rowRanges(widths: sizes.map(\.width), proposal: proposal)
            let origins = Self.origins(sizes: sizes, rows: ranges,
                                       itemSpacing: Self.itemSpacing,
                                       rowSpacing: Self.rowSpacing, in: rect)
            for (index, origin) in origins.enumerated() {
                subviews[index].place(at: origin,
                                      anchor: .topLeading,
                                      proposal: ProposedViewSize(width: sizes[index].width,
                                                                 height: sizes[index].height))
            }
        }
    }

    /// The tab strip, the selected metric's section label and sparkline.
    private var graphSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            TabStripLayout {
                ForEach(GraphTab.allCases, id: \.self) { tab in
                    Button {
                        graphTab.tab = tab
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(graphTab.tab == tab ? .primary : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(graphTab.tab == tab ? [.isSelected] : [])
                }
            }
            sectionLabel(graphTitle, help: graphHelp)
            Sparkline(values: graphValues,
                      color: store.gaugeColor(id: graphGaugeID, default: graphDefaultColor),
                      window: config.graphSampleWindow,
                      fixedAxisMax: graphFixedAxisMax,
                      emptyLabel: graphEmptyLabel,
                      onOpenColorPanel: { onOpenGaugeColorPanel?(graphGaugeID) })
                .frame(height: 88)
                .help(graphSparklineHelp)
        }
    }

    private var graphTitle: LocalizedStringKey {
        switch graphTab.tab {
        case .decode: return "DECODE SPEED · TOK/S"
        case .prefill: return "PREFILL SPEED · TOK/S"
        case .cache: return "CACHE HIT RATE · %"
        case .gpu: return "GPU · %"
        case .cpu: return "CPU · %"
        case .ram: return "RAM · %"
        case .ttft: return "TTFT P50 · MS"
        case .itl: return "ITL P50 · MS"
        }
    }

    private var graphGaugeID: String {
        switch graphTab.tab {
        case .decode: return "graph"
        case .prefill: return "prefill"
        case .cache: return "cached"
        case .gpu: return "gpu"
        case .cpu: return "cpu"
        case .ram: return "mem"
        case .ttft: return "ttft"
        case .itl: return "itl"
        }
    }

    /// The matching gauge's default color, so the line follows the gauge.
    private var graphDefaultColor: Color {
        switch graphTab.tab {
        case .decode: return .blue
        case .prefill: return .purple
        case .cache: return .orange
        case .gpu: return .green
        case .cpu: return .cyan
        case .ram: return .green
        case .ttft: return .pink
        case .itl: return .yellow
        }
    }

    private var graphValues: [Double] {
        switch graphTab.tab {
        case .decode: return store.tpsHistory
        case .prefill: return store.prefillTpsHistory
        case .cache: return store.cacheHitHistory
        case .gpu: return store.gpuHistory
        case .cpu: return store.cpuHistory
        case .ram: return store.ramHistory
        case .ttft: return store.ttftHistory
        case .itl: return store.itlHistory
        }
    }

    /// The tok/s and latency tabs autoscale to their peak; the percentage
    /// tabs are fixed 0–100.
    private var graphFixedAxisMax: Double? {
        switch graphTab.tab {
        case .decode, .prefill, .ttft, .itl: return nil
        case .cache, .gpu, .cpu, .ram: return 100
        }
    }

    private var graphEmptyLabel: LocalizedStringKey {
        switch graphTab.tab {
        case .decode: return "no decode samples yet"
        case .prefill: return "no prefill samples yet"
        case .cache: return "no cache samples yet"
        case .gpu: return "no gpu samples yet"
        case .cpu: return "no cpu samples yet"
        case .ram: return "no ram samples yet"
        case .ttft: return "no ttft samples yet"
        case .itl: return "no itl samples yet"
        }
    }

    private var graphHelp: LocalizedStringKey {
        switch graphTab.tab {
        case .decode:
            return "The last \(config.graphSampleWindow) tok/s samples, taken every \(refreshText) while a request is generating. Idle time isn't part of the graph; the sample count is set by the graph span and UI refresh in Settings."
        case .prefill:
            return "The last \(config.graphSampleWindow) tok/s samples, taken every \(refreshText) while a request is prefilling. Idle time isn't part of the graph; the sample count is set by the graph span and UI refresh in Settings."
        case .cache:
            return "Cache hit rate over the last \(config.graphSampleWindow) polls, one sample every \(refreshText). The sample count is set by the graph span and UI refresh in Settings."
        case .gpu:
            return "GPU utilization over the last \(config.graphSampleWindow) polls, one sample every \(refreshText). The sample count is set by the graph span and UI refresh in Settings."
        case .cpu:
            return "CPU utilization over the last \(config.graphSampleWindow) polls, one sample every \(refreshText). The sample count is set by the graph span and UI refresh in Settings."
        case .ram:
            return "RAM in use over the last \(config.graphSampleWindow) polls, one sample every \(refreshText). The sample count is set by the graph span and UI refresh in Settings."
        case .ttft:
            return "TTFT (p50) in ms over the last \(config.graphSampleWindow) polls, one sample every \(refreshText): the server's median time to first token across its recent requests, not a per-request figure. The sample count is set by the graph span and UI refresh in Settings."
        case .itl:
            return "ITL (p50) in ms over the last \(config.graphSampleWindow) polls, one sample every \(refreshText): the server's median per-token step time across its recent requests, not a per-request figure. The sample count is set by the graph span and UI refresh in Settings."
        }
    }

    private var graphSparklineHelp: LocalizedStringKey {
        let tail = " Samples are evenly spaced by count, not by wall-clock time; the dotted line is the average of the samples shown. Right-click to pick the line's color."
        switch graphTab.tab {
        case .decode:
            return "Decode speed (tok/s): the last \(config.graphSampleWindow) samples taken while a request is generating, every \(refreshText) (span and UI refresh in Settings).\(tail)"
        case .prefill:
            return "Prefill speed (tok/s): the last \(config.graphSampleWindow) samples taken while a request is prefilling, every \(refreshText) (span and UI refresh in Settings).\(tail)"
        case .cache:
            return "Cache hit rate (%): the last \(config.graphSampleWindow) polls, one sample every \(refreshText).\(tail)"
        case .gpu:
            return "GPU utilization (%): the last \(config.graphSampleWindow) polls, one sample every \(refreshText).\(tail)"
        case .cpu:
            return "CPU utilization (%): the last \(config.graphSampleWindow) polls, one sample every \(refreshText).\(tail)"
        case .ram:
            return "RAM in use (%): the last \(config.graphSampleWindow) polls, one sample every \(refreshText).\(tail)"
        case .ttft:
            return "TTFT (p50) (ms): the last \(config.graphSampleWindow) polls, one sample every \(refreshText) — the server's median time to first token across its recent requests.\(tail)"
        case .itl:
            return "ITL (p50) (ms): the last \(config.graphSampleWindow) polls, one sample every \(refreshText) — the server's median per-token step time across its recent requests.\(tail)"
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(store.effectiveRunning ? "Splash" : store.state.label)
                    .font(.system(size: 13, weight: .semibold))
            }
            .contentShape(Rectangle())
            .help(statusHelp)
            if store.isExternalServer {
                Text("external")
                    .font(.system(size: 9, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .foregroundColor(.secondary)
                    .help("This server wasn't started by Splash Menu Bar (e.g. run from a terminal). Stop still shuts it down; quitting the app leaves it running.")
            }
            Spacer()
            if store.thermalState != nil || store.chipTemperatureC != nil {
                HStack(spacing: 4) {
                    if let thermal = store.thermalState {
                        Circle()
                            .fill(thermalColor(thermal))
                            .frame(width: 7, height: 7)
                        Text(thermal)
                            .font(.system(size: 10, weight: .medium))
                    }
                    if let c = store.chipTemperatureC {
                        if store.thermalState != nil {
                            Text("·").font(.system(size: 10)).foregroundColor(.secondary)
                        }
                        Text(config.temperatureUnit.format(celsius: c))
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .contentShape(Capsule())
                .help(headerPillHelp)
            }
            let pinTitle: LocalizedStringKey = store.panelPinned ? "Unpin" : "Pin"
            let pinHelp: LocalizedStringKey = store.panelPinned
                ? "Pinned: this panel stays open until you unpin it, and you can drag it anywhere by its top edge. Click to unpin and snap it back under the menu bar."
                : "Pin this panel open, so clicking elsewhere, pressing Esc or using its buttons doesn't close it. Pinned, you can drag it anywhere on screen by its top edge."
            Button(action: { onAction(.togglePin) }) {
                Image(systemName: store.panelPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12))
                    .rotationEffect(.degrees(store.panelPinned ? 0 : 45))
                    .foregroundColor(store.panelPinned ? .accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pinTitle)
            .help(pinHelp)
            Button(action: { onAction(.settings) }) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings (⌘,): edit the splash serve options. Saving restarts the server.")
        }
        .foregroundColor(.primary)
    }

    // MARK: - Startup

    private var startupCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(store.startupTitle ?? String(localized: "Starting splash…"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if let f = store.startupFraction {
                    Text("\(Int((f * 100).rounded(.down)))%")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
            }
            if let f = store.startupFraction {
                ProgressView(value: min(max(f, 0), 1))
                    .progressViewStyle(.linear)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }
            HStack {
                if let detail = store.startupDetail {
                    Text(detail)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                if let began = store.startupBegan {
                    Text(Fmt.duration(Date().timeIntervalSince(began)))
                        .monospacedDigit()
                }
            }
            .font(.system(size: 10))
            .foregroundColor(.secondary)
            if let line = store.lastOutputLine {
                Text(line)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        .help("What splash is doing before it can serve: the current stage, download progress (size · speed · time left), time since launch, and its latest output line.")
    }

    private func crashCard(_ info: CrashInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("splash exited")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(info.description)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            ForEach(Array(store.crashLines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.12)))
        .help("splash exited: \(info.description). The lines below are its last output; select the text to copy it. Press Start to run it again.")
    }

    /// Our child exited while an external splash serves the port.
    private func externalServerCard(_ info: CrashInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("splash exited")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(info.description)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Text("A splash server started outside the app is serving port \(store.serverPort ?? config.port), so the app uses that one. Restart runs splash from the app instead.")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(store.crashLines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)))
        .help("The splash this app started exited, but an externally started splash is serving port \(store.serverPort ?? config.port) — the app is using that server. Restart shuts it down and runs splash from the app with the current settings.")
    }

    /// The child exited because a service that is NOT splash holds the
    /// port: not a crash to fix, and nothing to adopt.
    private func portOccupiedCard(_ info: CrashInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("port in use")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(info.description)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Text("Something else (not splash) is serving port \(config.port), so the splash the app started exited. Stop that service — or change the port in Settings — then press Start.")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(store.crashLines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        .help("A service other than splash is listening on port \(config.port) — the splash this app started exited because the port was taken. Stop the other service or change the port in Settings.")
    }

    /// A splash release newer than the installed one: update through
    /// Homebrew or by replacing the Splash.app (DMG) install (the button
    /// confirms first), then optionally restart the server onto the new
    /// version.
    private var updateCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.accentColor)
                Text("splash \(store.latestVersion ?? "") available")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Update Splash") { onAction(.update) }
                    .controlSize(.small)
                    .help(store.splashInstall == .app
                          ? "Confirm and update splash to \(store.latestVersion ?? String(localized: "the newest version")) by replacing the Splash app (DMG) install; afterwards the server can be restarted onto it."
                          : "Confirm and update splash to \(store.latestVersion ?? String(localized: "the newest version")) through Homebrew; afterwards the server can be restarted onto it.")
            }
            if store.splashInstall == .app {
                Text(String(format: String(localized: "Installed: %@. Update Splash replaces the Splash app (DMG) install; the Splash app can also update itself (Splash ▸ Check for Updates…)."), store.installedVersion ?? "?"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Installed: \(store.installedVersion ?? "?"). The update runs `brew upgrade \(SplashInstaller.formula)`.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.1)))
        .help(store.splashInstall == .app
              ? "A newer splash release is available. Update Splash replaces the Splash app (DMG) install; the Splash app can also update itself (Splash ▸ Check for Updates…)."
              : "A newer splash release is available. Update Splash runs brew upgrade for the splash formula; the server restarts only if you confirm it afterwards.")
    }

    /// An app release newer than the running one: update through Homebrew
    /// or by downloading the new DMG (the button confirms first), then
    /// relaunch onto the new version.
    private var appUpdateCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.accentColor)
                Text("Splash Menu Bar \(store.appLatestVersion ?? "") available")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Update App") { onAction(.updateApp) }
                    .controlSize(.small)
                    .help(store.appInstallIsBrew == false
                          ? "Confirm and update Splash Menu Bar to \(store.appLatestVersion ?? String(localized: "the newest version")) by downloading the new DMG from GitHub; the app relaunches afterwards."
                          : "Confirm and update Splash Menu Bar to \(store.appLatestVersion ?? String(localized: "the newest version")) through Homebrew; the app relaunches afterwards.")
            }
            if store.appInstallIsBrew == false {
                Text(String(format: String(localized: "Installed: %@. Update App downloads the new Splash Menu Bar DMG from GitHub; the app relaunches afterwards."), store.appInstalledVersion ?? "?"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Installed: \(store.appInstalledVersion ?? "?"). The update runs `brew upgrade --cask splashmenubar`.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.1)))
        .help(store.appInstallIsBrew == false
              ? "A newer Splash Menu Bar release is available. Update App downloads the new DMG from GitHub and replaces the copy in /Applications; the app relaunches afterwards."
              : "A newer Splash Menu Bar release is available. Update App runs brew upgrade for the splashmenubar cask; the app relaunches onto it.")
    }

    /// A warning while the server is up but its inference engine is not:
    /// the app's child (the Python wrapper) stays alive across engine
    /// crashes, so without this the flyout would look healthy.
    private var engineWarning: (title: String, detail: String, color: Color)? {
        if store.metalHealthy == false {
            return (String(localized: "Engine error"),
                    String(localized: "Metal is reporting a failure; requests may fail or hang until splash is restarted.\(failuresSuffix)"),
                    .red)
        }
        if store.engineRecovering {
            return (String(localized: "Engine recovering"),
                    String(localized: "The inference engine crashed and is restarting; requests can't be served until it's back.\(restartsSuffix)"),
                    .orange)
        }
        if store.engineRestarts > 0 || store.engineFailures > 0 {
            return (String(localized: "Engine unstable"),
                    String(localized: "The inference engine has crashed and restarted since startup;\(restartsSuffix) if it keeps happening, restart splash."),
                    .orange)
        }
        return nil
    }

    /// The no-progress warning: a request has been in flight for over a
    /// minute without generating or processing a token.
    private var stuckCard: (title: String, detail: String, color: Color) {
        (String(localized: "Request appears stuck"),
         String(localized: "No progress for 1 minute: a request is still in flight, but nothing is being generated or processed. It may be a Metal hang — Restart usually clears it."),
         .orange)
    }

    private var restartsSuffix: String {
        store.engineRestarts > 0 ? String(localized: " Restarted \(store.engineRestarts)× since startup.") : ""
    }

    /// " N engine failure(s) since startup." — Plural picks the CLDR category
    /// (keys "engineFailures.one"/"engineFailures.other").
    private var failuresSuffix: String {
        store.engineFailures > 0 ? Plural.format("engineFailures", store.engineFailures) : ""
    }

    /// First launch with no server running: point at Settings to pick a
    /// model, then Start (the server no longer starts on its own by default).
    private var setupTipCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb")
                    .foregroundColor(.yellow)
                Text("Get started")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(action: { onAction(.dismissSetupTip) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss tip")
                .help("Hide this tip.")
            }
            Text("No splash server is running. Open Settings to choose a splash model, then press ▶ Start. To have the server start whenever the app launches, turn on Start 'splash' server on launch.")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Open Settings…", action: { onAction(.settings) })
                .controlSize(.small)
                .help("Choose a model and other splash options.")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.12)))
    }

    private func warningCard(_ warn: (title: String, detail: String, color: Color)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(warn.title)
                .font(.system(size: 12, weight: .semibold))
            Text(warn.detail)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(warn.color.opacity(0.14)))
        .help(warn.detail)
    }

    /// The flyout header's tooltip: the status line, plus the version of
    /// the splash server (when one is serving).
    var statusHelp: String {
        let base: String
        if store.isStartingUp {
            base = String(localized: "Yellow: splash is starting (downloading or loading the model).")
        } else if store.effectiveRunning {
            base = store.endpointReady || store.readyModel != nil
                ? String(localized: "Green: splash is running and ready for requests.")
                : String(localized: "Green: splash is running.")
        } else {
            switch store.state {
            case .crashed(let info):
                base = String(localized: "Red: splash exited unexpectedly (\(info.description)). Press Start to run it again.")
            default:
                base = String(localized: "Gray: splash is stopped. Press Start to run it.")
            }
        }
        if let version = store.serverVersion {
            return base + "\nsplash " + version
        }
        return base
    }

    private var statusColor: Color {
        if store.isStartingStatus { return .yellow }
        if store.effectiveRunning { return .green }
        switch store.state {
        case .crashed: return .red
        default: return .gray
        }
    }

    /// Hover text for the header pill: thermal state and chip temperature,
    /// whichever are known.
    private var headerPillHelp: String {
        var parts: [String] = []
        if let s = store.thermalState {
            parts.append(String(localized: """
            Thermal state of this Mac: macOS's system-wide thermal-pressure state, reported to the app through splash.
            \(thermalMeaning(s))
            Levels: nominal → fair → serious → critical.
            The OS sets it from the whole system and changes it slowly, so it can temporarily disagree with the chip temperature shown next to it.
            """))
        }
        if let c = store.chipTemperatureC {
            parts.append(String(localized: "Chip temperature: \(config.temperatureUnit.format(celsius: c)) — the hottest CPU/GPU die sensor, read directly by the app (not from splash). The unit follows the Temperature setting; System uses the computer's region."))
        }
        return parts.joined(separator: "\n")
    }

    private func thermalMeaning(_ s: String) -> String {
        switch s {
        case "nominal":
            return String(localized: "Nominal: normal temperature, no thermal limits.")
        case "fair":
            return String(localized: "Fair: slightly warm. Fans may spin up and macOS may trim background work; speeds are usually unaffected.")
        case "serious":
            return String(localized: "Serious: hot. macOS is throttling the CPU and GPU, so tok/s and prefill speed will drop.")
        case "critical":
            return String(localized: "Critical: very hot. Heavy throttling until the Mac cools down.")
        default:
            return String(localized: "Current state: \(s).")
        }
    }

    private func pressureColor(_ p: String) -> Color {
        switch p {
        case "normal": return .green
        case "warning": return .yellow
        default: return .red
        }
    }

    private func thermalColor(_ s: String) -> Color {
        switch s {
        case "nominal": return .green
        case "fair": return .orange
        case "serious": return .orange
        default: return .red
        }
    }

    /// While this app's own server runs but the Splash app's UI can't see
    /// it (the GUI tracks only the child it spawned): say so, plainly.
    private var hiddenFromSplashUICard: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
            Text("The Splash app's UI won't show this server: it only reflects servers launched from its own window.")
                .font(.system(size: 11))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Low Power Mode caps the CPU/GPU: one quiet line, not a card — it's
    /// a machine setting, not a server problem.
    private var lowPowerLine: some View {
        HStack(spacing: 4) {
            Image(systemName: "bolt.slash")
                .font(.system(size: 9))
            Text("Low Power Mode is on — expect slower decode")
                .font(.system(size: 10))
        }
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("macOS's Low Power Mode (System Settings → Battery) limits the CPU and GPU, so decode and prefill speeds will be lower than on full power.")
    }

    // MARK: - Gauges

    /// The tok/s ring's full mark: a round number at or above the highest
    /// speed in the speed graph's window (its top gridline, the same
    /// formula), so a server topping out past 100 tok/s still reads on the
    /// ring instead of pinning it.
    var tpsScale: Double {
        let vals = Array(store.tpsHistory.suffix(config.graphSampleWindow))
        let peak = max(vals.max() ?? 0, store.gaugeTokensPerSecond ?? 0)
        return Sparkline.axis(for: peak).max
    }

    /// Average decode speed of the samples the speed graph shows — the same
    /// window as the graph's dotted average line.
    var tpsAverage: Double? {
        let vals = Array(store.tpsHistory.suffix(config.graphSampleWindow))
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }

    private var gauges: some View {
        HStack(spacing: 12) {
            RingGauge(
                value: store.gaugeTokensPerSecond.map { min($0 / tpsScale, 1) },
                color: store.gaugeColor(id: "tok", default: .blue),
                center: Fmt.double(store.gaugeTokensPerSecond),
                detail: tpsAverage.map { Fmt.double($0) },
                caption: "tok/s",
                help: "Decode speed: tokens generated per second right now, or the average since splash started when idle. The ring auto-scales to the speed graph's window: full ring = a round number at or above the highest tok/s it shows (the graph's top gridline), so 180 tok/s reads instead of pinning the ring. Below the value: the average of the samples the speed graph shows (its dotted line). Right-click to pick the ring's color.",
                onOpenColorPanel: { onOpenGaugeColorPanel?("tok") }
            )
            RingGauge(
                // While a prompt prefills, the ring fills with its progress.
                value: store.prefillFraction
                    ?? store.gaugePrefillTokensPerSecond.map { min($0 / 500, 1) },
                color: store.gaugeColor(id: "prefill", default: .purple),
                // Prefilling: % done, time left under it. Otherwise: speed.
                center: store.prefillFraction.map { "\(Int($0 * 100))%" }
                    ?? Fmt.double(store.gaugePrefillTokensPerSecond, 0),
                detail: store.prefillFraction == nil ? nil
                    : store.prefillETASeconds.map { Fmt.eta($0) },
                caption: "prefill",
                help: "While a prompt is prefilling: how much of it is done (the ring fills as it goes) and the estimated time left. Otherwise: prefill speed in tokens per second, from the last prefill or the average since splash started; a full ring = 500 tok/s. Right-click to pick the ring's color.",
                onOpenColorPanel: { onOpenGaugeColorPanel?("prefill") }
            )
            RingGauge(
                value: store.gaugeCacheFraction,
                color: store.gaugeColor(id: "cached", default: .orange),
                center: Fmt.percent(store.gaugeCacheFraction),
                caption: "cached",
                help: "KV cache hit rate since the server started: the share of prompt tokens served from the cache instead of being prefilled again (the per-request figure is LAST REQUEST → Input / cached). Right-click to pick the ring's color.",
                onOpenColorPanel: { onOpenGaugeColorPanel?("cached") }
            )
            HStack(spacing: 6) {
                BarGauge(
                    value: store.system.gpu,
                    color: store.gaugeColor(id: "gpu", default: .green),
                    caption: "GPU",
                    help: "GPU use across the whole Mac: share of time the GPU was busy, as Activity Monitor reports it. Right-click to pick the bar's color.",
                    onOpenColorPanel: { onOpenGaugeColorPanel?("gpu") }
                )
                BarGauge(
                    value: store.system.cpu,
                    color: store.gaugeColor(id: "cpu", default: .cyan),
                    caption: "CPU",
                    help: "CPU use across the whole Mac: share of all cores' time spent busy since the last refresh. Right-click to pick the bar's color.",
                    onOpenColorPanel: { onOpenGaugeColorPanel?("cpu") }
                )
                BarGauge(
                    value: store.system.memory,
                    color: memBarColor,
                    caption: "RAM",
                    help: "\(memoryHelp) Right-click to pick the bar's color; while the pressure is warning or critical the bar shows that color instead.",
                    onOpenColorPanel: { onOpenGaugeColorPanel?("mem") }
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    private var memoryHelp: String {
        let counts: String
        if let used = store.system.memoryUsedBytes, let total = store.system.memoryTotalBytes {
            counts = String(localized: "Memory used across the whole Mac (app memory + wired + compressed, as Activity Monitor counts it): \(Fmt.bytes(Int(used))) of \(Fmt.bytes(Int(total)))")
        } else {
            counts = String(localized: "Memory used across the whole Mac (app memory + wired + compressed, as Activity Monitor counts it)")
        }
        return String(localized: "\(counts). The bar's color follows the server's memory-pressure report — \(pressureHelp)")
    }

    /// Explains the Mem bar's green/yellow/red coloring and the current
    /// pressure.
    private var pressureHelp: String {
        let colors = String(localized: "green = normal, yellow = warning, red = critical")
        guard let p = store.memoryPressure else {
            return String(localized: "\(colors); the server hasn't reported one yet.")
        }
        let now: String
        switch p {
        case "normal":
            now = String(localized: "normal — the Mac has memory to spare")
        case "warning":
            now = String(localized: "warning — the system is under memory load; splash's requests may be slower or suspended")
        case "critical":
            now = String(localized: "critical — macOS is reclaiming memory aggressively; splash may refuse or drop requests until it eases off")
        default:
            now = p
        }
        return String(localized: "\(colors); right now: \(now).")
    }

    /// The Mac-RAM bar's color: the user's pick, except while the server's
    /// memory-pressure report is warning or critical — the warning always
    /// wins over a decorative choice.
    private var memBarColor: Color {
        if let p = store.memoryPressure,
           p == "warning" || p == "critical" {
            return pressureColor(p)
        }
        return store.gaugeColor(id: "mem", default: .green)
    }

    // MARK: - Sections

    private var lastRequest: some View {
        VStack(spacing: 4) {
            row("Output (last)", Fmt.int(store.last?.output) + " tok",
                help: "Tokens the last request generated.")
            row("Input / cached", "\(Fmt.int(store.last?.input)) / \(Fmt.int(store.last?.cached))",
                help: "Prompt tokens of the last request / how many of them were reused from the prompt cache instead of being prefilled again. Of the uncached rest, a further share could still read KV that other requests had already computed — the niche \"deduplicated\" figure, no longer shown as its own row.")
            row("TTFT (last)", Fmt.seconds(store.last?.ttftSeconds),
                help: "Time to first token of the last request: from arrival until its first output token (mostly prefill).")
            row("Tok/cycle", Fmt.double(store.last?.tokensPerCycle),
                help: "Tokens produced per decode cycle with the draft model: 1 + accepted draft tokens per cycle. Higher means speculative decoding is paying off.")
        }
    }

    private var load: some View {
        VStack(spacing: 4) {
            row("Requests", requestsSummary,
                help: "Requests completed since splash started, plus any cancelled or failed.")
            if let fraction = store.prefillFraction {
                // Same "6m 04s" shape as the ring's detail, not "364.3s".
                let eta = store.prefillETASeconds.map { String(localized: " · \(Fmt.eta($0)) left") } ?? ""
                row("Prefill", "\(Int(fraction * 100))% · \(Fmt.int(store.prefillRemainingTokens)) tok" + eta,
                    help: "Progress of the prompt being processed now: % done · tokens remaining · estimated time left at the current prefill speed.")
            }
            if store.decodeGeneratedTokens != nil {
                row("Decode", decodeSummary,
                    help: "Progress of a request generating now: tokens produced · time spent generating · estimated time left when the request has a max-tokens cap (at the current decode speed).")
            }
            row("TTFT (p50 / p95)", "\(Fmt.seconds(store.ttftP50)) / \(Fmt.seconds(store.ttftP95))",
                help: "Time to first token across requests: median / 95th percentile.")
            if store.itlP50 != nil || store.itlP95 != nil {
                row("ITL (p50 / p95)", "\(Fmt.ms(store.itlP50)) / \(Fmt.ms(store.itlP95))",
                    help: "Inter-token latency: the time between consecutive output tokens while generating, across requests (median / 95th percentile). For one stream at a time this is the perceived speed — 1000 ÷ ITL tokens per second — so lower is better.")
            }
            if store.decodeGapP50 != nil {
                row("Decode gap (p50 / p95)", "\(Fmt.ms(store.decodeGapP50)) / \(Fmt.ms(store.decodeGapP95))",
                    help: "Engine-caused pauses between output tokens (splash 1.7.0 and later): time generated tokens waited on the engine — e.g. prompt context read back from the SSD cache, or the engine rescheduling — as distinct from ITL, the model's own step time. Higher means the engine is stalling generation.")
            }
            row("Prefill / decode", "\(Fmt.double(store.prefillTokensPerSecond, 0)) / \(Fmt.double(store.lifetimeTokensPerSecond)) tok/s",
                help: "Average speeds since splash started: prompt processing (prefill) / generation (decode).")
            if store.draftedTokens != nil {
                row("Draft accept", draftSummary,
                    help: draftHelp)
            }
            row("Total output", Fmt.int(store.totalOutputTokens) + " tok",
                help: "Tokens generated across all requests since splash started.")
            row("Active", activeSummary,
                help: "Requests in flight right now: generating (decode) · processing their prompt (prefill) · waiting their turn (queued), plus how long the longest-waiting request has waited.")
            row("splash (server)", memorySummary,
                help: "Memory the splash server itself currently holds, as it reports it (— when it doesn't), plus its peak since the server started. Different from the RAM bar in the gauges, which is the whole Mac's memory use.")
            if store.kvAllocatedBytes != nil {
                row("KV cache", "\(Fmt.bytes(store.kvAllocatedBytes)) · \(Fmt.context(store.kvHitTokens)) tok reused",
                    help: "KV cache: server memory held for prompt context, and how many prompt tokens were served from it since startup instead of being prefilled again — high reuse is why similar prompts run fast.")
            }
            if let started = store.serverStartedAt {
                row("Uptime", Fmt.duration(Date().timeIntervalSince(started)),
                    help: "Time since the server started.")
            }
        }
    }

    private var todayStats: some View {
        VStack(spacing: 4) {
            if store.isExternalServer {
                // An adopted server has no log for the app to parse, so the
                // finished-requests list would always be empty: show the
                // count, don't offer the button.
                row("Requests", Fmt.int(store.todayCompleted) + " done",
                    help: "Requests completed today, from the server's lifetime counter minus the day's baseline. Works for adopted external servers too.")
            } else {
                HStack(spacing: 6) {
                    Text("Requests")
                        .font(.system(size: 11))
                    Spacer()
                    Button {
                        onAction(.requests)
                    } label: {
                        Text(Fmt.int(store.todayCompleted) + " done")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .contentShape(Rectangle())
                .help("Requests completed today, from the server's lifetime counter minus the day's baseline. Works for adopted external servers too.")
            }
            row("Output", Fmt.int(store.todayOutputTokens) + " tok",
                help: "Output tokens generated today, from the server's lifetime counter minus the day's baseline.")
            if let avgTTFT = store.todayStats.avgTTFT {
                row("TTFT (avg / p95)", "\(Fmt.seconds(avgTTFT)) / \(Fmt.seconds(store.todayStats.p95TTFT))",
                    help: "Today's average time to first token and approximate 95th percentile. Lower is better.")
            }
            if let avgTPS = store.todayStats.avgTokPerSecond {
                row("Avg tok/s", Fmt.double(avgTPS),
                    help: "Average decode speed across today's requests.")
            }
        }
    }

    /// Decode progress of the request generating now: "240 tok · 45s", with
    /// time-left when the request carries a max-tokens cap.
    private var decodeSummary: String {
        var s = Fmt.int(store.decodeGeneratedTokens) + " tok"
        if let age = store.decodeAgeSeconds { s += " · " + Fmt.duration(age) }
        if let maxTok = store.decodeMaxTokens, let gen = store.decodeGeneratedTokens,
           maxTok > gen, let rate = store.liveTokensPerSecond, rate > 0 {
            s += String(localized: " · ~\(Fmt.eta(Double(maxTok - gen) / rate)) left")
        }
        return s
    }

    /// "36%" while speculative decoding runs, "off" when the server reports
    /// no drafted tokens.
    private var draftSummary: String {
        guard let d = store.draftedTokens, d > 0 else { return String(localized: "off") }
        return Fmt.percent(store.draftAcceptance)
    }

    private var draftHelp: LocalizedStringKey {
        guard let d = store.draftedTokens, d > 0 else {
            return "Speculative decoding (a draft model proposing tokens ahead) is not in use: the server reports no drafted tokens, so the main model generates every token alone."
        }
        return "Speculative decoding: the share of the draft model's proposed tokens the main model accepted (\(d.formatted()) drafted since startup). Higher means the draft pays off; below ~40% it barely helps. LAST REQUEST's Tok/cycle is the same idea per request."
    }

    private var requestsSummary: String {
        var s = String(localized: "\(Fmt.int(store.completedCount)) done")
        if let c = store.cancelledCount, c > 0 { s += String(localized: " · \(c) cancelled") }
        if let f = store.failedCount, f > 0 { s += String(localized: " · \(f) failed") }
        return s
    }

    private var activeSummary: String {
        let d = store.decodingCount ?? 0
        let p = store.prefillingCount ?? 0
        let q = store.queuedCount ?? 0
        if d == 0 && p == 0 && q == 0 { return String(localized: "idle") }
        var s = String(localized: "\(d) decode · \(p) prefill · \(q) queued")
        // How long the queue has been backed up (only when there is one).
        if q > 0 || (store.waitingResources ?? 0) > 0,
           let ms = store.oldestWaitMs, ms > 0 {
            s += String(localized: " · waiting \(Fmt.ms(ms))")
        }
        return s
    }

    /// Server memory as "current · peak"; the peak only when it's above
    /// the current value, so an idle server reads a single number.
    private var memorySummary: String {
        guard let used = store.memoryUsedBytes else { return "—" }
        if let peak = store.memoryPeakBytes, peak > used {
            return String(localized: "\(Fmt.bytes(used)) · peak \(Fmt.bytes(peak))")
        }
        return Fmt.bytes(used)
    }

    /// Load time at startup, plus the current lifecycle: "3.1 s · released"
    /// or "3.1 s · reloading".
    private var weightsSummary: String {
        var s = store.weightsLoadSeconds.map { Fmt.seconds($0) } ?? "—"
        if store.weightsRestoring {
            s += String(localized: " · reloading")
        } else if store.weightsReleased {
            s += String(localized: " · released")
        }
        if store.weightsRestores > 0 { s += String(localized: " · \(store.weightsRestores) restored") }
        if store.weightsRestoreFailures > 0 { s += String(localized: " · \(store.weightsRestoreFailures) failed") }
        return s
    }

    private var weightsHelp: LocalizedStringKey {
        if let idle = store.weightsIdleReleaseSeconds {
            return "How long loading the model weights took at startup, plus their lifecycle. splash releases the weights and the prefix cache from memory after \(Int(idle)) s of idleness to give the RAM back, so the next request restores the weights (\"reloading\") and is slower, reading the prefix back from the SSD cache where it holds it."
        }
        return "How long loading the model weights took at startup, plus their lifecycle. splash can release the weights and the prefix cache from memory after idleness to give the RAM back, so the next request restores the weights (\"reloading\") and is slower, reading the prefix back from the SSD cache where it holds it."
    }

    /// The quick settings section: the Model menu and the controls that
    /// change how the server runs, in one group — Energy mode (splash
    /// 1.8.1+; applied live), the two that restart the server, and the
    /// memory release. All but the release are settings of the next Start
    /// too, so they stay while no server runs, read from the saved config
    /// and gated on the installed splash's version.
    private var quickSettings: some View {
        let running = store.effectiveRunning
        let version = store.serverVersion ?? store.installedVersion
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text("Model")
                    .font(.system(size: 11))
                Spacer()
                modelMenu
            }
            if let p = Self.energyModePercent(serverShare: store.gpuSharePercent,
                                              configShare: config.gpuShare,
                                              running: running, version: version),
               let g = Self.energyModeRow(percent: p, pausedMs: store.gpuSharePausedMs,
                                          running: running) {
                energyModeRow(percent: p, value: g.value, help: g.help)
            }
            if Self.showsLoopAdapter(model: store.modelFromStatus ?? store.readyModel
                                            ?? config.model) {
                loopAdapterRow
            }
            if Self.showsThinkingBudget(version: version) {
                thinkingBudgetRow
            }
            if Self.showsReleaseMemory(running: store.effectiveRunning,
                                       endpointReady: store.endpointReady,
                                       weightsReleased: store.weightsReleased,
                                       weightsRestoring: store.weightsRestoring) {
                releaseMemoryRow
            }
        }
    }

    /// The server section: what splash reports about itself — inputs, ANE,
    /// strict thinking, memory, cache, health and weights.
    private var serverInfo: some View {
        VStack(spacing: 4) {
            if !store.inputModalities.isEmpty {
                row("Input", store.inputModalities.joined(separator: " · "),
                    help: "Input types this server accepts in prompts.")
            }
            if store.aneState != nil {
                row("ANE", aneSummary,
                    help: "How the model's FFN (feed-forward) layers are split between the Apple Neural Engine (ANE) and the GPU: the percentage is the ANE's share of the work. ane = all on the ANE, split = shared, gpu = none (e.g. --disable-ane).")
            }
            // The strict-thinking mode, as the server reports it (splash
            // 1.8.1+) — the server's own figure, never derived from the
            // app's settings.
            if let t = Self.strictThinkingRow(mode: store.strictThinkingMode) {
                row("Strict thinking", t.value, help: LocalizedStringKey(t.help))
            }
            // How many requests this Mac's memory runs at once, when that
            // is fewer than the concurrency limit allows (splash 1.9.0+).
            if let m = Self.memoryFitsRow(store.concurrencyHold) {
                row("Memory fits", m.value, help: LocalizedStringKey(m.help))
            }
            if store.diskUsedBytes != nil || store.diskLimitBytes != nil
                || store.diskOffReason != nil {
                let d = diskSummary
                row("SSD cache", d.text, warn: d.warn,
                    help: diskHelp)
            }
            if let read = store.ssdReadBytes {
                row("SSD reads", Fmt.bytes(read),
                    help: "Bytes read from the SSD cache since the server started: spilled prompt context and streamed model weights. Shown only while the server has actually read from the SSD — e.g. a model whose experts stream from disk on a low-memory Mac.")
            }
            if store.statusAgeMs != nil || store.maxTickMs != nil {
                let h = healthSummary
                row("Health", h.text, warn: h.warn,
                    help: "splash's self-report: how old its own status snapshot is (it refreshes every event-loop tick, so normally ~0), and the longest loop tick since startup. A stale snapshot or a long tick means the server's loop is slow or blocked and requests stall.")
            }
            if store.weightsLoadSeconds != nil || store.weightsReleased
                || store.weightsRestoring || store.weightsRestores > 0
                || store.weightsRestoreFailures > 0 {
                row("Weights", weightsSummary,
                    help: weightsHelp)
            }
        }
    }

    /// "split · 56%" — how the ANE and GPU share the model's FFN layers.
    private var aneSummary: String {
        guard let s = store.aneState else { return "—" }
        if let share = store.aneShare {
            return "\(s) · \(Fmt.percent(share))"
        }
        return s
    }

    /// "2.1 / 16 GiB"; " · writes gated" (orange) while splash pauses
    /// writes; "off · reason" (orange) when the engine turned the SSD cache
    /// off the start asked for (e.g. no room on the disk).
    private var diskSummary: (text: String, warn: Bool) {
        guard let used = store.diskUsedBytes, let limit = store.diskLimitBytes else {
            if let reason = store.diskOffReason {
                return (String(localized: "off · \(reason)"), true)
            }
            return ("—", false)
        }
        var s = "\(Fmt.bytes(used)) / \(Fmt.bytes(limit))"
        let gated = store.diskWritesGated == true
        if gated { s += String(localized: " · writes gated") }
        if let reason = store.diskOffReason {
            s += " · " + String(localized: "off (\(reason))")
        }
        return (s, gated || store.diskOffReason != nil)
    }

    /// The SSD cache row's tooltip: what the row shows, plus the SSD cache's
    /// write rate and its SSD reads while the server reports them. Built as
    /// a String (like memoryHelp) and wrapped: a LocalizedStringKey that is
    /// not a key renders its own text, so the composed sentence survives.
    private var diskHelp: LocalizedStringKey { LocalizedStringKey(diskHelpText) }

    private var diskHelpText: String {
        let base: String
        if store.diskOffReason != nil {
            base = String(localized: "Persistent cache on disk (Settings: --max-cache-disk / --persistent-cache): splash asked for an SSD cache and the engine turned it off — the row names why.")
        } else if store.diskWritesGated == true {
            base = String(localized: "Persistent cache on disk (Settings: --max-cache-disk / --persistent-cache): used / limit. \"writes gated\" means splash is pausing cache writes (budget or disk full), so new context may not be cached.")
        } else {
            base = String(localized: "Persistent cache on disk (Settings: --max-cache-disk / --persistent-cache): used / limit.")
        }
        var extra: [String] = []
        if let h = store.diskWrittenLastHourBytes, let d = store.diskWrittenLastDayBytes,
           h > 0 || d > 0 {
            extra.append(String(localized: "Written \(Fmt.bytes(Int(h))) in the last hour, \(Fmt.bytes(Int(d))) in the last day."))
        }
        let kv = store.diskSpilledKvReadBytes ?? 0
        let w = store.diskWeightsReadBytes ?? 0
        if kv > 0, w > 0 {
            extra.append(String(localized: "Read from the SSD since startup: \(Fmt.bytes(kv)) of spilled prompt context, \(Fmt.bytes(w)) of streamed weights."))
        } else if w > 0 {
            extra.append(String(localized: "Read from the SSD since startup: \(Fmt.bytes(w)) of streamed weights."))
        } else if kv > 0 {
            extra.append(String(localized: "Read from the SSD since startup: \(Fmt.bytes(kv)) of spilled prompt context."))
        }
        return base + extra.joined(separator: " ")
    }

    /// "age 0 ms · tick 99 ms"; orange when the snapshot is stale (>2 s) or
    /// a loop tick ran long (>1.5 s).
    private var healthSummary: (text: String, warn: Bool) {
        let age = store.statusAgeMs
        let tick = store.maxTickMs
        let warn = (age.map { $0 > 2000 } ?? false) || (tick.map { $0 > 1500 } ?? false)
        return (String(localized: "age \(Fmt.ms(age)) · tick \(Fmt.ms(tick))"), warn)
    }

    /// The Energy mode row's value and tooltip, or nil when the row is
    /// hidden: the server reports no share at all (splash older than
    /// 1.8.1, or a poll that omits the block). Unlike the row it replaced
    /// this is a control, so 100% shows too — full tilt is a share the
    /// row can offer. The value is the server's own share: one of the
    /// presets' labels, or "NN%" for a share that is not one (Settings →
    /// Energy mode writes 50, 75 or 100; a hand-edited config need not).
    /// The tooltip is the old GPU share row's, adding the paused time
    /// when the server reports it and the row below 100%.
    static func energyModeRow(percent: Int?, pausedMs: Double?, running: Bool = true)
        -> (value: String, help: String)? {
        guard let percent else { return nil }
        // No server, so no report: the tooltip says the share is the next
        // Start's, not the server's.
        guard running else {
            return (energyModeLabel(percent),
                    String(localized: "The GPU share the next Start uses (splash 1.8.1+); below 100% the GPU draws less power and answers come slower. Change it here or in Settings → Energy mode."))
        }
        var help = String(localized: "GPU share (splash 1.8.1+): the share of the time the engine keeps the GPU at work, as the server reports it. Below 100% each command — prefill or decode — owes the engine a pause, so the GPU draws less power and the fans may slow down while answers come about that much slower. Change it in Settings → Energy mode.")
        if percent < 100, let pausedMs {
            help += " " + String(localized: "Paused \(pausedText(pausedMs)) since start.")
        }
        return (energyModeLabel(percent), help)
    }

    /// The share the Energy mode row stands on. A running server's own
    /// report — nil until it reports one, as an older server never does, and
    /// the row stays hidden. With no server, the share the next Start uses
    /// (the config's, 100 when unset) so the row is still there to set it,
    /// as long as the installed splash takes `--gpu-share` (1.8.1+).
    static func energyModePercent(serverShare: Int?, configShare: Int?, running: Bool,
                                  version: String?) -> Int? {
        if running { return serverShare }
        guard SplashVersion.isAtLeast(version, SplashConfig.gpuShareGate) else { return nil }
        return configShare ?? 100
    }

    /// One of the Energy mode picker's labels, or "NN%" for a share it
    /// doesn't offer. The picker's own presets — the strings the catalogs
    /// already carry for Settings — so the flyout and Settings read the
    /// same share the same way.
    static func energyModeLabel(_ percent: Int) -> String {
        switch percent {
        case 100: return String(localized: "High Performance (100%)")
        case 75: return String(localized: "Balanced (75%)")
        case 50: return String(localized: "Power Saver (50%)")
        default: return "\(percent)%"
        }
    }

    /// The Energy mode menu's rows: the three presets Settings offers, a
    /// checked current one, and — for a share that is not one of them — a
    /// checked row of its own, so the menu never shows a checkmark on a
    /// preset the server isn't running. `percent` nil shows no checkmark
    /// (the server reports no share to compare with).
    static func energyModeChoices(current: Int?) -> [(label: String, percent: Int)] {
        let presets = SettingsModel.gpuShareChoices
        var rows = presets.map { (energyModeLabel($0), $0) }
        if let current, !presets.contains(current) {
            rows.insert((energyModeLabel(current), current), at: 0)
        }
        return rows
    }

    /// The config a picked Energy mode leaves behind: `gpuShare` set to
    /// the share, or cleared for 100 — the server's own default, which
    /// Settings' "Server default" writes and which `serveArguments` then
    /// omits. Persisting it keeps a restart from silently reverting the
    /// live change.
    static func configWithEnergyMode(_ base: SplashConfig, percent: Int) -> SplashConfig {
        var c = base
        c.gpuShare = percent >= 100 ? nil : percent
        return c
    }

    /// Whether picking `percent` changes anything. While the server is up
    /// the share to compare with is the one it reports (the row's own
    /// checkmark) — an adopted or hand-started server can run a share the
    /// saved config doesn't know about, and picking the config's value
    /// then must still be sent. With no server, the config's share (100
    /// when unset) is what the next Start uses.
    static func energyModeIsCurrent(_ percent: Int, serverShare: Int?,
                                    configShare: Int?, running: Bool) -> Bool {
        let configured = configShare ?? 100
        return percent == (running ? (serverShare ?? configured) : configured)
    }

    /// The Loop adapter menu's rows, in order: Off and the two published
    /// adapters, plus a checked "Custom…" row when the stored value is
    /// neither — a folder or another Hub path. The choices and their
    /// strings come from `SettingsModel.LoopAdapterChoice`; the row's
    /// checkmark lands on the row the stored value stands for.
    static func loopAdapterChoices(current: String?)
        -> [(choice: SettingsModel.LoopAdapterChoice, label: String)] {
        let stored = current ?? ""
        let choice = SettingsModel.LoopAdapterChoice.derive(stored)
        var rows: [(SettingsModel.LoopAdapterChoice, String)] = [
            (.off, String(localized: "Off (default)")),
            (.two, String(localized: "Two passes")),
            (.three, String(localized: "Three passes"))
        ]
        if choice == .custom {
            rows.append((.custom, String(localized: "Custom…")))
        }
        return rows.map { ($0.0, $0.1) }
    }

    /// The Thinking budget menu's rows, in order: No cap and the three
    /// presets, plus a checked "Custom…" row when the stored budget is
    /// neither — a hand-edited 8,192, say. The counts come from
    /// `SettingsModel.ThinkingBudgetChoice`; the row's checkmark lands on
    /// the row the stored budget stands for.
    static func thinkingBudgetChoices(current: Int?)
        -> [(choice: SettingsModel.ThinkingBudgetChoice, label: String)] {
        let choice = SettingsModel.ThinkingBudgetChoice.derive(current)
        var rows: [(SettingsModel.ThinkingBudgetChoice, String)] = [
            (.noCap, String(localized: "No cap (default)"))
        ]
        for preset in SettingsModel.ThinkingBudgetChoice.offered {
            rows.append((preset, SettingsModel.ThinkingBudgetChoice.label(of: preset)))
        }
        if choice == .custom {
            rows.append((.custom, String(localized: "Custom…")))
        }
        return rows.map { ($0.0, $0.1) }
    }

    /// Whether the flyout offers the Loop adapter row: only a
    /// Qwen4-35B-A3B build takes one (Settings disables its picker for
    /// any other family, and the start leaves the flag off), read
    /// off the model the server is serving, else the ready one, else the
    /// configured one.
    static func showsLoopAdapter(model: String?) -> Bool {
        guard let model, !model.isEmpty else { return false }
        return SplashModels.takesLoopAdapter(model)
    }

    /// Whether the flyout offers the Thinking budget row: the splash that
    /// serves, or with no server the one installed, must know
    /// `--thinking-token-budget` (`SplashConfig.thinkingTokenBudgetGate`).
    /// Nil and older versions don't, so the row stays hidden rather than
    /// offer a change the start would drop.
    static func showsThinkingBudget(version: String?) -> Bool {
        SplashVersion.isAtLeast(version, SplashConfig.thinkingTokenBudgetGate)
    }

    /// Whether the flyout offers the "Free memory now" button: the server
    /// is up and answering, and its weights are loaded — already released
    /// or on their way back, there is nothing to release.
    static func showsReleaseMemory(running: Bool, endpointReady: Bool,
                                   weightsReleased: Bool,
                                   weightsRestoring: Bool) -> Bool {
        running && endpointReady && !weightsReleased && !weightsRestoring
    }

    /// The "Free memory now" outcome, as the row's inline text: what the
    /// server's answer to `POST /v1/memory/release` means for the user.
    /// `nil` clears the line.
    static func releaseOutcomeText(_ result: StatusClient.ReleaseResult) -> String? {
        switch result {
        case .released: return String(localized: "Released the weights from memory.")
        case .busy: return String(localized: "A request is running; the weights stay in memory.")
        case .error: return String(localized: "Couldn't release the weights.")
        }
    }

    /// The config a picked Loop adapter leaves behind: `loopAdapter` set
    /// to the preset's Hub path, or cleared for Off.
    static func configWithLoopAdapter(_ base: SplashConfig,
                                      choice: SettingsModel.LoopAdapterChoice)
        -> SplashConfig {
        var c = base
        // Only the two published adapters are offered here: a Custom
        // adapter's own path lives in Settings' text field.
        c.loopAdapter = choice == .custom ? base.loopAdapter : choice.storedValue("")
        return c
    }

    /// The config a picked Thinking budget leaves behind:
    /// `thinkingTokenBudget` set to the preset's count, or cleared for
    /// No cap.
    static func configWithThinkingBudget(_ base: SplashConfig,
                                         choice: SettingsModel.ThinkingBudgetChoice)
        -> SplashConfig {
        var c = base
        c.thinkingTokenBudget = choice.storedValue(nil)
        return c
    }

    /// The strict-thinking row's value and tooltip, or nil when the row
    /// is hidden: the mode is off or unreported (splash older than 1.8.1,
    /// or a poll that omits the block). The value is the mode as the
    /// server reports it — "auto" or "on", like the ANE row's raw state.
    static func strictThinkingRow(mode: String?) -> (value: String, help: String)? {
        guard let mode, mode == "auto" || mode == "on" else { return nil }
        return (mode, String(localized: "Strict thinking, as the server reports it (splash 1.8.1+): never end a reply while the model is still thinking — some models stop mid-thought, which leaves a coding agent a reply of reasoning alone. Auto holds only the requests that offer tools — an agent's turns; On holds every thinking request. Change it in Settings → Finish thinking."))
    }

    /// The "Memory fits" row's value and tooltip, or nil when the store has
    /// nothing to show (splash older than 1.9.0, or memory holds every
    /// lane at every typical context — then there is nothing to say). The
    /// value pairs each typical context with the requests that fit in
    /// memory at it, in the server's order.
    static func memoryFitsRow(_ hold: ConcurrencyHold?) -> (value: String, help: String)? {
        guard let hold else { return nil }
        let value = hold.typical
            .map { "\($0.requests) x \(Fmt.tokens($0.context))" }
            .joined(separator: " · ")
        let help = String(localized: "Memory fits (splash 1.9.0+): how many requests the model's memory runs at once at each of those typical prompt contexts — fewer than the \(hold.lanes) the concurrency limit allows, so the rest wait for memory. To fit more at once, use State format bf16, a smaller Max context, or Language only (Settings).")
        return (value, help)
    }

    /// The GPU share tooltip's paused time, humanized: "850 ms", "12.3 s",
    /// then minutes and hours like the Uptime row.
    static func pausedText(_ ms: Double) -> String {
        ms < 60_000 ? Fmt.ms(ms) : Fmt.duration(ms / 1000)
    }

    /// The Model row as a menu: picking another model switches the served
    /// model (the server restarts with it), "Open in Finder" opens the
    /// model's folder in the Hugging Face cache (when the repo is in it),
    /// and "Custom…" opens Settings to type any OWNER/REPO[:VARIANT].
    private var modelMenu: some View {
        let id = store.modelFromStatus ?? store.readyModel ?? config.model
        let url = SplashModels.storageURL(for: id)
        return Menu {
            if let url {
                Button("Open in Finder") { NSWorkspace.shared.open(url) }
                    .help("Open the folder in the Hugging Face cache where the model's files are stored.")
                Divider()
            }
            modelChoicesMenu(current: id)
            Divider()
            Button("Custom…") { onAction(.settings) }
                .help("Type any OWNER/REPO[:VARIANT] model in Settings.")
        } label: {
            HStack(spacing: 6) {
                Text(id)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .contentShape(Rectangle())
        }
        // The default menu style: borderlessButton collapses the label
        // (value and chevron lose their spacing), the default keeps it
        // with a subtle pill background.
        .menuIndicator(.hidden)
        .help(modelMenuHelp)
    }

    /// The model choices in the Model menu, grouped as the Settings picker
    /// is: Downloaded (with the size on disk) first, then Not downloaded
    /// (with the download size). The served model gets a checkmark and is
    /// disabled — it is already the served one.
    @ViewBuilder
    private func modelChoicesMenu(current: String) -> some View {
        let downloaded = settings.modelChoices.filter {
            settings.downloadedSizes[$0.id] != nil
        }
        let available = settings.modelChoices.filter {
            settings.downloadedSizes[$0.id] == nil && SplashModels.isSuggested($0.id)
        }
        let other = settings.modelChoices.filter {
            settings.downloadedSizes[$0.id] == nil && !SplashModels.isSuggested($0.id)
        }
        if !downloaded.isEmpty {
            Section("Downloaded") {
                ForEach(downloaded) { m in
                    Button {
                        onAction(.switchModel(m.id))
                    } label: {
                        if m.id == current {
                            Label {
                                Text("\(m.id) — \(Fmt.bytes(Int(settings.downloadedSizes[m.id] ?? 0)))")
                            } icon: {
                                Image(systemName: "checkmark")
                            }
                        } else {
                            Text("\(m.id) — \(Fmt.bytes(Int(settings.downloadedSizes[m.id] ?? 0)))")
                        }
                    }
                    .disabled(m.id == current)
                }
            }
        }
        if !available.isEmpty {
            Section("Recommended") {
                ForEach(available) { m in
                    Button {
                        onAction(.switchModel(m.id))
                    } label: {
                        if let gb = m.downloadGB {
                            Text("\(m.id) · \(gb) GB")
                        } else {
                            Text(m.id)
                        }
                    }
                }
            }
        }
        if !other.isEmpty {
            Section("Other") {
                ForEach(other) { m in
                    Button {
                        onAction(.switchModel(m.id))
                    } label: {
                        if let gb = m.downloadGB {
                            Text("\(m.id) · \(gb) GB")
                        } else {
                            Text(m.id)
                        }
                    }
                }
            }
        }
    }

    /// The Model menu's tooltip: what's served, its (static) context window
    /// — the former Context row — and what clicking the row offers.
    private var modelMenuHelp: LocalizedStringKey {
        let context = Fmt.context(store.maxContextTokens
                                  ?? parseContext(store.readyContext))
        return "The model splash is serving (Hugging Face repo:variant); context window \(context) tokens (prompt + output for one request). Click to switch model — the server restarts with it — or open the model's folder in Finder; Custom… opens Settings."
    }

    /// The Energy mode row: the share as a menu of the three presets
    /// Settings offers — the server's reported one, or with no server the
    /// saved one the next Start uses. Picking one asks a running server to
    /// take it live (`POST /v1/gpu-share`) — no restart — and the app
    /// persists it so the next start keeps it. The share that is not a
    /// preset shows as "NN%", with a menu row of its own checked.
    private func energyModeRow(percent current: Int, value: String, help: String) -> some View {
        HStack(spacing: 6) {
            Text("Energy mode")
                .font(.system(size: 11))
            Spacer()
            Menu {
                ForEach(Self.energyModeChoices(current: current), id: \.percent) { row in
                    Button {
                        onAction(.setEnergyMode(row.percent))
                    } label: {
                        if row.percent == current {
                            Label {
                                Text(row.label)
                            } icon: {
                                Image(systemName: "checkmark")
                            }
                        } else {
                            Text(row.label)
                        }
                    }
                    .disabled(row.percent == current)
                }
            } label: {
                HStack(spacing: 6) {
                    Text(value)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            // The default menu style, as the Model menu's: borderlessButton
            // collapses the label.
            .menuIndicator(.hidden)
        }
        .contentShape(Rectangle())
        .help(LocalizedStringKey(help))
    }

    /// The Loop adapter row: a menu of Off and the two published
    /// adapters, plus "Custom…" (which opens Settings) when the stored
    /// value is another adapter. Picking one restarts the server with it,
    /// as the Model menu's picks do. Only a Qwen4-35B-A3B takes one.
    private var loopAdapterRow: some View {
        let current = SettingsModel.LoopAdapterChoice.derive(config.loopAdapter ?? "")
        return HStack(spacing: 6) {
            Text("Loop adapter")
                .font(.system(size: 11))
            Spacer()
            Menu {
                ForEach(Self.loopAdapterChoices(current: config.loopAdapter), id: \.choice) { row in
                    if row.choice == .custom {
                        Button {
                            onAction(.settings)
                        } label: {
                            Label {
                                Text(row.label)
                            } icon: {
                                Image(systemName: "checkmark")
                            }
                        }
                    } else {
                        Button {
                            onAction(.setLoopAdapter(row.choice))
                        } label: {
                            if row.choice == current {
                                Label {
                                    Text(row.label)
                                } icon: {
                                    Image(systemName: "checkmark")
                                }
                            } else {
                                Text(row.label)
                            }
                        }
                        .disabled(row.choice == current)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(loopAdapterValue(current))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
        }
        .contentShape(Rectangle())
        // The key's literals are split across source lines and Swift
        // concatenates them in a `let`, as Settings' help strings do.
        .help(loopAdapterHelp)
    }

    /// The Loop adapter row's tooltip.
    private var loopAdapterHelp: LocalizedStringKey {
        let key = "--loop-adapter: runs Qwen4-35B-A3B looped, its middle layers running again for each token. Click to change it — the server "
            + "restarts with the pick; Custom… opens Settings."
        return LocalizedStringKey(Bundle.main.localizedString(forKey: key, value: nil, table: nil))
    }

    /// The Loop adapter row's value: the stored choice's own label —
    /// "Custom…" when the stored value is neither Off nor a preset.
    private func loopAdapterValue(_ choice: SettingsModel.LoopAdapterChoice) -> String {
        switch choice {
        case .off: return String(localized: "Off (default)")
        case .two: return String(localized: "Two passes")
        case .three: return String(localized: "Three passes")
        case .custom: return String(localized: "Custom…")
        }
    }

    /// The Thinking budget row: a menu of No cap and the three presets,
    /// plus "Custom…" (which opens Settings) when the stored budget is
    /// another count. Picking one restarts the server with it. Shown only
    /// on a server that knows `--thinking-token-budget`.
    private var thinkingBudgetRow: some View {
        let current = SettingsModel.ThinkingBudgetChoice.derive(config.thinkingTokenBudget)
        return HStack(spacing: 6) {
            Text("Thinking budget")
                .font(.system(size: 11))
            Spacer()
            Menu {
                ForEach(Self.thinkingBudgetChoices(current: config.thinkingTokenBudget),
                        id: \.choice) { row in
                    if row.choice == .custom {
                        Button {
                            onAction(.settings)
                        } label: {
                            Label {
                                Text(row.label)
                            } icon: {
                                Image(systemName: "checkmark")
                            }
                        }
                    } else {
                        Button {
                            onAction(.setThinkingBudget(row.choice))
                        } label: {
                            if row.choice == current {
                                Label {
                                    Text(row.label)
                                } icon: {
                                    Image(systemName: "checkmark")
                                }
                            } else {
                                Text(row.label)
                            }
                        }
                        .disabled(row.choice == current)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(thinkingBudgetValue(current))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
        }
        .contentShape(Rectangle())
        .help(thinkingBudgetHelp)
    }

    /// The Thinking budget row's tooltip.
    private var thinkingBudgetHelp: LocalizedStringKey {
        let key = "--thinking-token-budget (splash 1.7.2+): the most thinking tokens a request may spend before splash closes its thinking. Click to "
            + "change it — the server restarts with the pick; Custom… opens Settings."
        return LocalizedStringKey(Bundle.main.localizedString(forKey: key, value: nil, table: nil))
    }

    /// The Thinking budget row's value: the stored budget's own label.
    private func thinkingBudgetValue(_ choice: SettingsModel.ThinkingBudgetChoice) -> String {
        switch choice {
        case .noCap: return String(localized: "No cap (default)")
        case .custom: return String(localized: "Custom…")
        default: return SettingsModel.ThinkingBudgetChoice.label(of: choice)
        }
    }

    /// The "Free memory now" row: asks the server to release the model
    /// weights (and, on splash 1.7.5+, the prefix cache) from memory now,
    /// instead of waiting for its idle release. The outcome shows inline
    /// for a few seconds; the button is disabled while the request runs.
    private var releaseMemoryRow: some View {
        HStack(spacing: 6) {
            // The button names itself, so the left side is the outcome's:
            // it gets the row's width, and two lines before it truncates.
            if let outcome = store.releaseOutcome {
                Text(outcome)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { onAction(.releaseMemory) } label: {
                Text("Free memory now")
                    .font(.system(size: 10, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.releaseMemoryInFlight)
            .help(releaseMemoryHelp)
        }
        .contentShape(Rectangle())
    }

    /// The "Free memory now" button's tooltip.
    private var releaseMemoryHelp: LocalizedStringKey {
        let key = "Release the model weights from memory now, to give the RAM back. The next request restores them and is slower, reading the prefix "
            + "back from the SSD cache where it holds it. splash releases them on its own after a while of idleness."
        return LocalizedStringKey(Bundle.main.localizedString(forKey: key, value: nil, table: nil))
    }

    private var endpointURL: URL {
        let port = store.serverPort ?? config.port
        let s = store.readyURL ?? "http://127.0.0.1:\(port)"
        return URL(string: s) ?? URL(string: "http://127.0.0.1:\(port)")!
    }

    private func parseContext(_ s: String?) -> Int? {
        guard let s else { return nil }
        if s.hasSuffix("K") {
            return Int(s.dropLast()).flatMap { $0 * 1000 }
        }
        return Int(s)
    }

    private func row(_ label: LocalizedStringKey, _ value: String, secondary: Bool = false, warn: Bool = false, help: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(secondary ? .secondary : .primary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(warn ? .orange : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .help(help)
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 8) {
            if store.effectiveRunning {
                Button(action: { onAction(.stop) }) {
                    Image(systemName: "stop.fill")
                        .frame(width: 16, height: 16)
                        .foregroundColor(Color(red: 0.75, green: 0.1, blue: 0.1))
                }
                .accessibilityLabel("Stop")
                .buttonStyle(.bordered)
                .help("Stop the splash server on this port, including one started outside the app.")
                Button(action: { onAction(.restart) }) {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 16, height: 16)
                }
                .accessibilityLabel("Restart")
                .buttonStyle(.bordered)
                .help("Stop splash and start it again with the current settings.")
            } else {
                Button(action: { onAction(.start) }) {
                    Image(systemName: "play.fill")
                        .frame(width: 16, height: 16)
                        .foregroundColor(Color(red: 0.1, green: 0.55, blue: 0.2))
                }
                .accessibilityLabel("Start")
                .buttonStyle(.bordered)
                .help("Start splash serve with the current settings.")
                Button(action: { onAction(.restart) }) {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 16, height: 16)
                }
                .accessibilityLabel("Restart")
                .buttonStyle(.bordered)
                .help("Stop splash and start it again with the current settings.")
            }
            Spacer()
            benchmarkButton
            shareMenu
            Button(action: { NSWorkspace.shared.open(endpointURL) }) {
                Image(systemName: "globe")
                    .frame(width: 16, height: 16)
            }
            .accessibilityLabel("WebUI")
            .buttonStyle(.bordered)
            .help("Opens splash's chat page in the default browser.")
            Button(action: { onAction(.logs) }) {
                Image(systemName: "scroll")
                    .frame(width: 16, height: 16)
            }
            .accessibilityLabel("Logs")
            .buttonStyle(.bordered)
            .help("Logs: the app's and the server's log channels, with filter, category, follow and copy/export.")
            Button(action: { onAction(.quit) }) {
                Image(systemName: "power")
                    .frame(width: 16, height: 16)
            }
            .accessibilityLabel("Quit")
            .buttonStyle(.bordered)
            .help("Quit Splash Menu Bar. When the app started the server, a dialog asks whether to stop it or leave it running; a server started elsewhere keeps running.")
        }
        .controlSize(.small)
    }

    /// The flyout's benchmark menu: pick how long the run lasts and the
    /// fixed cycle repeats for it, its aggregate figures going on the
    /// share card. Disabled beside a request in flight — the run needs
    /// the server to itself — and while it runs (the icon turns into a
    /// spinner, then a check mark for as long as the result row is up —
    /// the Share button's check mark pattern).
    private var benchmarkButton: some View {
        Menu {
            ForEach(BenchmarkRunner.durations, id: \.self) { seconds in
                Button(String(format: String(localized: "Benchmark for %@"),
                              durationLabel(seconds))) {
                    onAction(.runBenchmark(seconds))
                }
            }
        } label: {
            if store.benchmarkRunning {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
            } else if store.benchmarkNotice != nil {
                Image(systemName: "checkmark")
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: "speedometer")
                    .frame(width: 16, height: 16)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Run benchmark")
        .disabled(!store.effectiveRunning || store.hasActiveRequests
                    || store.benchmarkRunning)
        .help(benchmarkHelp)
    }

    /// The menu item for one offered duration.
    private func durationLabel(_ seconds: Int) -> String {
        switch seconds {
        case 1: return String(localized: "1 s")
        case 5: return String(localized: "5 s")
        case 10: return String(localized: "10 s")
        case 30: return String(localized: "30 s")
        case 60: return String(localized: "1 m")
        case 300: return String(localized: "5 m")
        case 600: return String(localized: "10 m")
        default: return "\(seconds) s"
        }
    }

    private var benchmarkHelp: LocalizedStringKey {
        if store.benchmarkRunning {
            return "Benchmark running — three fixed requests; the figures go on the benchmark image."
        }
        if !store.effectiveRunning {
            return "Run benchmark: a short decode, a cold prefill and a cached-prefix TTFT — start the server first."
        }
        if store.hasActiveRequests {
            return "Wait for the running request to finish — the benchmark needs the server to itself."
        }
        return "Run benchmark: a short decode, a cold prefill and a cached-prefix TTFT against the server, so the benchmark image's figures are comparable between machines."
    }

    /// The 401's explanation: the server wants an API key the app
    /// doesn't have, or has wrong.
    private var apiKeyMismatchCard: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "key")
                .font(.system(size: 11))
            Text("The server requires an API key — set it in Settings → Server.")
                .font(.system(size: 11))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .foregroundColor(.orange)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the last benchmark run measured, for the few seconds the
    /// flyout shows it: the run's only in-flyout feedback.
    private func benchmarkNoticeCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 11))
            Text(verbatim: text)
                .font(.system(size: 11))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Why the last benchmark run failed, for the few seconds the
    /// flyout shows it.
    private func benchmarkErrorCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11))
            Text(verbatim: text)
                .font(.system(size: 11))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .foregroundColor(.orange)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Copy, save or open the benchmark image. Disabled until there is a
    /// model and a decode speed to put on it.
    private var shareMenu: some View {
        Menu {
            Button("Copy benchmark image") { onAction(.copyBenchmark) }
            Button("Save benchmark image…") { onAction(.saveBenchmark) }
            Button("Open benchmark image…") { onAction(.openBenchmark) }
        } label: {
            Image(systemName: store.benchmarkCopied ? "checkmark" : "square.and.arrow.up")
                .frame(width: 16, height: 16)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!BenchmarkSnapshot.isAvailable(store: store, config: config))
        .accessibilityLabel("Share")
        .help("Share an image of this Mac, the model, its speeds and the decode graph. Available once the server has generated something.")
    }

    private func sectionLabel(_ text: LocalizedStringKey, help: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .tracking(1.2)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .help(help)
    }

    /// A collapsible section's header: the section's centered label with a
    /// chevron, in the section labels' style (small caps, centered,
    /// secondary). Clicking the row toggles the section; the choice persists
    /// between launches. The chevron points where the content will go.
    private func sectionHeader(_ text: LocalizedStringKey,
                               expanded: Bool,
                               help: LocalizedStringKey,
                               toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                Text(text)
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1.2)
                    .foregroundColor(.secondary)
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Window dragging

/// Drag handle for the window: SwiftUI doesn't move a borderless panel by
/// its background on its own. Enabled, it shows an open hand (closed while
/// dragging) and moves the window; disabled, it ignores the mouse entirely.
/// A tracking area sets the cursor because cursor rects don't update in a
/// non-activating panel while another app is active.
struct WindowDragArea: NSViewRepresentable {
    let enabled: Bool

    final class DragView: NSView {
        var enabled = false {
            didSet { if !enabled, hovering { NSCursor.arrow.set(); hovering = false } }
        }
        private var hovering = false

        override var mouseDownCanMoveWindow: Bool { enabled }

        override func hitTest(_ point: NSPoint) -> NSView? {
            enabled ? super.hitTest(point) : nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                owner: self))
        }

        override func mouseEntered(with event: NSEvent) {
            guard enabled else { return }
            hovering = true
            NSCursor.openHand.set()
        }

        override func mouseMoved(with event: NSEvent) {
            // Buttons in the header (pin, settings) keep the arrow.
            guard enabled else { return }
            let p = convert(event.locationInWindow, from: nil)
            let overSelf = window?.contentView?.hitTest(
                window?.contentView?.convert(event.locationInWindow, from: nil) ?? .zero) === self
            if bounds.contains(p), overSelf { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
        }

        override func mouseExited(with event: NSEvent) {
            guard hovering else { return }
            hovering = false
            NSCursor.arrow.set()
        }

        override func mouseDown(with event: NSEvent) {
            guard enabled, let window else { return super.mouseDown(with: event) }
            NSCursor.closedHand.set()
            window.performDrag(with: event)
            NSCursor.openHand.set()
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {
        view.enabled = enabled
    }
}

// MARK: - Ring gauge

struct RingGauge: View {
    let value: Double?
    let color: Color
    let center: String
    /// Optional second line under `center`, e.g. a progress percentage.
    var detail: String? = nil
    let caption: LocalizedStringKey
    var help: LocalizedStringKey = ""
    /// Right-click opens the ring's color panel; nil disables the menu.
    var onOpenColorPanel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 6)
                if let v = value {
                    Circle()
                        .trim(from: 0, to: min(max(v, 0), 1))
                        .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 0) {
                    Text(center)
                        .font(.system(size: detail == nil ? 13 : 12, weight: .semibold, design: .rounded))
                    if let detail {
                        Text(detail)
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(color)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 7)
            }
            .frame(width: 54, height: 54)
            Text(caption)
                .font(.system(size: 9, weight: .medium))
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundColor(.secondary)
        }
        .contentShape(Rectangle())
        .help(help)
        .contextMenu {
            if let open = onOpenColorPanel {
                Button("Color…") { open() }
            }
        }
    }
}

// MARK: - Bar gauge

/// Vertical bar for a 0...1 fraction, sized to sit beside a RingGauge: the
/// percentage above the bar, the caption below in line with the rings'.
struct BarGauge: View {
    let value: Double?
    let color: Color
    let caption: LocalizedStringKey
    var help: LocalizedStringKey = ""
    /// Right-click opens the bar's color panel; nil disables the menu.
    var onOpenColorPanel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 3) {
            VStack(spacing: 2) {
                Text(Fmt.percent(value))
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                GeometryReader { geo in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.12))
                        if let v = value {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(color)
                                .frame(height: geo.size.height * min(max(v, 0), 1))
                        }
                    }
                }
                .frame(width: 12)
            }
            .frame(width: 26, height: 54)
            Text(caption)
                .font(.system(size: 9, weight: .medium))
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundColor(.secondary)
        }
        .contentShape(Rectangle())
        .help(help)
        .contextMenu {
            if let open = onOpenColorPanel {
                Button("Color…") { open() }
            }
        }
    }
}

// MARK: - Sparkline

/// Line graph of tok/s samples, evenly spaced by sample count (idle time
/// isn't plotted), with area fill, gridlines and an average line.
struct Sparkline: View {
    let values: [Double]
    var color: Color
    /// How many of the latest samples to plot (the Settings graph span at the
    /// configured refresh interval).
    var window: Int = 90
    /// A fixed axis top with 0/25/50/75/100 ticks (the percentage graphs);
    /// nil autoscales to the peak like the tok/s graphs.
    var fixedAxisMax: Double? = nil
    /// Shown while there are at most one sample.
    var emptyLabel: LocalizedStringKey = "no decode samples yet"
    /// Right-click opens the line's color panel; nil disables the menu.
    var onOpenColorPanel: (() -> Void)? = nil
    /// Behind the average's value; the shared image needs a solid fill.
    var averageBackground = AnyShapeStyle(.regularMaterial)

    private let topPad: CGFloat = 6
    private let bottomPad: CGFloat = 4

    var body: some View {
        let vals = Array(values.suffix(window))
        let axis = fixedAxisMax.map { (max: $0, ticks: [0.0, 25, 50, 75, 100]) } ?? Self.axis(for: vals.max() ?? 0)
        let avg = vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count)
        let gutter = Self.gutter(forLabels: axis.ticks.map(Self.label))
        GeometryReader { geo in
            let plot = CGRect(
                x: gutter, y: topPad,
                width: max(1, geo.size.width - gutter - 4),
                height: max(1, geo.size.height - topPad - bottomPad)
            )
            let yFor = { (v: Double) -> CGFloat in
                plot.maxY - CGFloat(v / axis.max) * plot.height
            }
            ZStack(alignment: .topLeading) {
                if vals.count > 1 {
                    // Gridlines and labels at round tick values.
                    Path { p in
                        for t in axis.ticks {
                            p.move(to: CGPoint(x: plot.minX, y: yFor(t)))
                            p.addLine(to: CGPoint(x: plot.maxX, y: yFor(t)))
                        }
                    }
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    ForEach(axis.ticks, id: \.self) { t in
                        Text(Self.label(t))
                            .font(.system(size: 9, weight: .medium).monospacedDigit())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: gutter - 4, alignment: .trailing)
                            .position(x: (gutter - 4) / 2, y: yFor(t))
                    }

                    let pts = points(vals, in: plot, yFor: yFor)
                    Path { p in
                        p.move(to: CGPoint(x: plot.minX, y: plot.maxY))
                        for pt in pts { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
                        p.closeSubpath()
                    }
                    .fill(color.opacity(0.22))
                    Path { p in
                        for (i, pt) in pts.enumerated() {
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                    }
                    .stroke(color, lineWidth: 1.5)

                    // Average: dotted line with its value at the right end.
                    if let avg {
                        let y = yFor(avg)
                        Path { p in
                            p.move(to: CGPoint(x: plot.minX, y: y))
                            p.addLine(to: CGPoint(x: plot.maxX, y: y))
                        }
                        .stroke(Color.primary.opacity(0.75),
                                style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        Text("avg \(Fmt.double(avg))")
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            .foregroundColor(.primary.opacity(0.85))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(averageBackground))
                            .fixedSize()
                            .position(x: plot.maxX - 26, y: y < plot.minY + 10 ? y + 8 : y - 8)
                    }
                } else {
                    Text(emptyLabel)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.05)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contextMenu {
            if let open = onOpenColorPanel {
                Button("Color…") { open() }
            }
        }
    }

    private func points(_ vals: [Double], in plot: CGRect, yFor: (Double) -> CGFloat) -> [CGPoint] {
        vals.enumerated().map { i, v in
            CGPoint(x: plot.minX + CGFloat(i) / CGFloat(vals.count - 1) * plot.width, y: yFor(v))
        }
    }

    /// A 0-based axis whose top is a round number at or above `maxValue`,
    /// with 3–5 ticks at a 1/2/2.5/5 × 10ⁿ step. Degenerate inputs (±∞,
    /// NaN, values whose `top` would overflow, denormals whose step
    /// collapses to 0) degrade to the default axis: they used to make
    /// `stride(from:through:by:)` never terminate, freezing the main
    /// thread — one bad poll value could hang the whole flyout.
    static func axis(for maxValue: Double) -> (max: Double, ticks: [Double]) {
        guard maxValue.isFinite, maxValue > 0 else { return (1, [0, 0.5, 1]) }
        let rough = maxValue / 4
        let mag = pow(10, floor(log10(rough)))
        let step = [1, 2, 2.5, 5, 10].map { $0 * mag }.first { $0 >= rough } ?? 10 * mag
        let top = (maxValue / step).rounded(.up) * step
        let through = top + step / 2
        // `top` overflows to +∞ for values near the Double max, and a
        // collapsed step makes it NaN; either way the bound is not finite.
        guard through.isFinite else { return (1, [0, 0.5, 1]) }
        let ticks = stride(from: 0, through: through, by: step).map { $0 }
        return (top, ticks)
    }

    static func label(_ v: Double) -> String {
        // `Int(v)` traps for an integral value beyond Int's range (a finite
        // but absurd /status rate, e.g. 1e20, reaches here as an axis
        // tick); `Int(exactly:)` is nil for those, and they print in full.
        if let whole = Int(exactly: v) { return String(whole) }
        return String(format: v == v.rounded() ? "%.0f" : "%.1f", v)
    }

    /// Width reserved left of the plot for the Y-axis labels: room for the
    /// widest tick label at 9 pt (about 6 pt a character with padding), and
    /// never under 26 pt, which fits three digits. A fixed 26 pt wrapped
    /// "2000" onto two lines on the prefill graph, whose speeds run into the
    /// thousands.
    static func gutter(forLabels labels: [String]) -> CGFloat {
        let widest = labels.map(\.count).max() ?? 0
        return max(26, CGFloat(widest) * 6 + 8)
    }
}
