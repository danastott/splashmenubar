// The shareable benchmark image: one card with the Mac, the model, the
// speeds and the decode graph, for pasting into a post or a bug report.

import AppKit
import SwiftUI

/// The figures the card shows, frozen at the moment the user shares.
struct BenchmarkSnapshot {
    var chip: String
    var memoryGB: Int
    var model: String
    /// The variant tag ("UD-Q4_K_M"), when the model id carries one.
    var variant: String?
    var splashVersion: String?
    /// Average decode speed: of the graphed samples, else the server's own
    /// average since it started.
    var decodeTps: Double
    var peakDecodeTps: Double?
    var prefillTps: Double?
    var ttftSeconds: Double?
    var cacheHitRate: Double?
    /// Below 100 the GPU is held back, which the card has to say.
    var gpuSharePercent: Int?
    var lowPowerMode: Bool
    /// The decode graph's samples (empty when there are none yet).
    var samples: [Double]
    var graphColor: Color
    var date: Date
    /// The last benchmark run's figures, when one has run. The card then
    /// shows those instead of whatever traffic was graphed — a traffic
    /// figure compares nothing to anyone else's — and says so.
    var benchmark: BenchmarkResult?

    /// Whether `make` would return a card. The Share button asks on every
    /// redraw, so this skips the chip lookup and the history copies.
    static func isAvailable(store: MetricsStore, config: SplashConfig) -> Bool {
        guard store.effectiveRunning,
              let id = store.modelFromStatus ?? store.readyModel else { return false }
        return decodeSpeed(store: store, config: config) != nil
            || store.benchmarkResult?.model == id
    }

    /// The card's headline figure: the average of the graphed samples, else
    /// the server's own average. nil when neither is a usable speed.
    private static func decodeSpeed(store: MetricsStore, config: SplashConfig) -> Double? {
        let samples = store.tpsHistory.suffix(config.graphSampleWindow)
        guard let speed = average(samples) ?? store.lifetimeTokensPerSecond,
              speed.isFinite, speed > 0 else { return nil }
        return speed
    }

    /// nil until there is a model and a decode speed to report — the
    /// benchmark run's, once one has run, else whatever traffic was
    /// graphed.
    static func make(store: MetricsStore, config: SplashConfig,
                     chip: String = hardwareChipName(),
                     memoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
                     date: Date = Date()) -> BenchmarkSnapshot? {
        guard store.effectiveRunning,
              let id = store.modelFromStatus ?? store.readyModel else { return nil }
        // The run's figures, only while the served model still matches:
        // a switch or restart must not put one model's numbers under
        // another's name.
        let benchmark = store.benchmarkResult.flatMap { $0.model == id ? $0 : nil }
        let samples = Array(store.tpsHistory.suffix(config.graphSampleWindow))
        // The benchmark run's figures win over the traffic's: they are
        // the comparable ones. The traffic graph still draws — it is
        // this Mac's live decode — but its peak and cache figures stay
        // off a benchmark card, which reports the fixed run alone.
        let decode: Double?
        if let benchmark {
            decode = benchmark.decodeTps
        } else {
            decode = decodeSpeed(store: store, config: config)
        }
        guard let decode, decode.isFinite, decode > 0 else { return nil }
        let name = modelName(id)
        return BenchmarkSnapshot(
            chip: chip,
            memoryGB: Int(memoryBytes / 1_073_741_824),
            model: name.model,
            variant: name.variant,
            splashVersion: store.serverVersion,
            decodeTps: decode,
            peakDecodeTps: benchmark == nil ? samples.max() : nil,
            prefillTps: benchmark?.prefillTps
                ?? (average(store.prefillTpsHistory.suffix(config.graphSampleWindow))
                    ?? store.prefillTokensPerSecond),
            ttftSeconds: benchmark?.cachedTTFTSeconds ?? store.ttftP50,
            cacheHitRate: benchmark == nil ? store.cacheHitRate : nil,
            gpuSharePercent: store.gpuSharePercent.flatMap { $0 < 100 ? $0 : nil },
            lowPowerMode: store.lowPowerMode,
            samples: samples,
            graphColor: store.gaugeColor(id: "graph", default: .blue),
            // A benchmark card is dated by its run, not by the moment
            // it happens to be shared.
            date: benchmark?.date ?? date,
            benchmark: benchmark)
    }

    static func average(_ values: some Collection<Double>) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// The model id split into name and variant. Only the last path
    /// component is kept, so a model served from a local folder never puts
    /// the user's home directory into a public image.
    static func modelName(_ id: String) -> (model: String, variant: String?) {
        let leaf = id.split(separator: "/").last.map(String.init) ?? id
        let parts = leaf.split(separator: ":", maxSplits: 1).map(String.init)
        return (MenuBarStatus.shortModelName(leaf),
                parts.count > 1 ? parts[1] : nil)
    }

    /// "Apple M5 Max"
    static func hardwareChipName() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else {
            return "Apple silicon"
        }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else {
            return "Apple silicon"
        }
        return String(cString: bytes)
    }
}

/// The card itself, 600 × 315 pt: rendered at 2× it is the 1200 × 630 that
/// social sites show uncropped.
struct BenchmarkCardView: View {
    let snapshot: BenchmarkSnapshot

    static let size = CGSize(width: 600, height: 315)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: snapshot.model)
                        .font(.system(size: 22, weight: .bold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let variant = snapshot.variant {
                        Text(verbatim: variant)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 16)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: snapshot.chip)
                        .font(.system(size: 15, weight: .semibold))
                    Text(verbatim: "\(snapshot.memoryGB) GB")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                figure(Fmt.double(snapshot.decodeTps),
                       String(localized: "average decode tok/s"), size: 40)
                if let peak = snapshot.peakDecodeTps {
                    figure(Fmt.double(peak), String(localized: "peak tok/s"))
                }
                if let prefill = snapshot.prefillTps {
                    figure(Fmt.double(prefill, 0), String(localized: "prefill tok/s"))
                }
                if let ttft = snapshot.ttftSeconds {
                    // Milliseconds: a cached-prefix hit answers in tens
                    // of milliseconds, which one-decimal seconds would
                    // round to a meaningless "0.0s".
                    figure(Fmt.ms(ttft * 1000),
                           snapshot.benchmark != nil
                               ? String(localized: "TTFT (cached)")
                               : String(localized: "TTFT (p50)"))
                }
                if let cache = snapshot.cacheHitRate {
                    figure(Fmt.percent(cache), String(localized: "cache hit"))
                }
            }
            // A line needs two samples; with fewer the card leaves the space
            // empty rather than showing the flyout's "no samples" label.
            if snapshot.samples.count > 1 {
                Sparkline(values: snapshot.samples,
                          color: snapshot.graphColor,
                          window: snapshot.samples.count,
                          // ImageRenderer can't draw a material.
                          averageBackground: AnyShapeStyle(Color(white: 0.16)))
                    .frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Text(verbatim: footnote)
                Spacer(minLength: 8)
                Text(verbatim: "github.com/danastott/splashmenubar")
                    .fontWeight(.semibold)
            }
            .font(.system(size: 10))
            .foregroundColor(.secondary)
        }
        .foregroundColor(.primary)
        .padding(22)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(white: 0.09))
        .environment(\.colorScheme, .dark)
    }

    private func figure(_ value: String, _ caption: String, size: CGFloat = 22) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: value)
                .font(.system(size: size, weight: .bold).monospacedDigit())
            Text(verbatim: caption)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary)
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// Splash version, date, the benchmark's mark, and whatever was
    /// holding the speed back.
    private var footnote: String {
        var parts: [String] = []
        if let v = snapshot.splashVersion { parts.append("splash \(v)") }
        parts.append(snapshot.date.formatted(date: .abbreviated, time: .omitted))
        // The figures came from the fixed benchmark run, not from
        // whatever traffic happened to be running: say so, so the card
        // is read as what it is.
        if snapshot.benchmark != nil { parts.append(String(localized: "measured benchmark")) }
        if let share = snapshot.gpuSharePercent { parts.append("GPU \(share)%") }
        if snapshot.lowPowerMode { parts.append(String(localized: "Low Power Mode")) }
        return parts.joined(separator: " · ")
    }
}

/// Renders the card and hands it to the clipboard or a file.
enum BenchmarkShare {
    static let fileName = "splash-benchmark.png"

    @MainActor
    static func png(_ snapshot: BenchmarkSnapshot) -> Data? {
        let renderer = ImageRenderer(content: BenchmarkCardView(snapshot: snapshot))
        renderer.scale = 2
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    @discardableResult
    static func copy(_ png: Data, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setData(png, forType: .png)
    }
}
