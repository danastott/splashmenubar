import XCTest
@testable import SplashMenuBar

final class SettingsModelTests: XCTestCase {
    /// One instance per test class run is enough: the validation under test
    /// only reads the port/model fields, and each init kicks a background
    /// Hugging Face cache scan we don't want to repeat per assertion.
    private lazy var settings: SettingsModel = {
        let m = SettingsModel(config: .default)
        m.model = "owner/repo:V"
        m.customModel = false
        return m
    }()

    func testPortValidation() {
        for good in ["8081", " 1234 ", "1", "65535"] {
            settings.port = good
            XCTAssertNil(settings.portError, "expected no error for port \(good)")
        }
        for bad in ["0", "65536", "99999", "abc", "12 34", ""] {
            settings.port = bad
            XCTAssertNotNil(settings.portError, "expected an error for port \(bad)")
            XCTAssertFalse(settings.isValid, "Save must be blocked for port \(bad)")
        }
    }

    func testModelValidation() {
        settings.port = "8081"
        settings.model = "owner/repo"
        XCTAssertNil(settings.modelError)
        XCTAssertTrue(settings.isValid)
        for bad in ["", "   "] {
            settings.model = bad
            XCTAssertNotNil(settings.modelError, "expected an error for model \(bad)")
            XCTAssertFalse(settings.isValid, "Save must be blocked for model \(bad)")
        }
    }

    func testAsConfigUsesTypedValues() {
        settings.port = "9000"
        settings.model = "owner/repo:V"
        XCTAssertTrue(settings.isValid)
        XCTAssertEqual(settings.asConfig.port, 9000)
        XCTAssertEqual(settings.asConfig.model, "owner/repo:V")
    }

    func testWhitespaceIsTrimmed() {
        settings.port = " 9000 "
        settings.model = "  owner/repo:V  "
        XCTAssertNil(settings.portError)
        XCTAssertNil(settings.modelError)
        XCTAssertEqual(settings.asConfig.port, 9000)
        XCTAssertEqual(settings.asConfig.model, "owner/repo:V")
    }

    /// The splash 1.7.x settings fields carry through form → config: the
    /// typed values when set, and nil when at the default (the form's
    /// "auto (default)" / "int8 (default)" picks pass no flag).
    func testNewFlagFieldsRoundTrip() {
        var c = SplashConfig.default
        c.maxConcurrentRequests = 6
        c.samplingDefaults = "top_k=4096"
        c.activations = "bf16"
        c.verifyRows = "all"
        c.cachedStates = "exact"
        c.recalibrateANE = true
        c.weights = "auto"
        c.shutdownTimeout = 10
        c.cacheHistorySpacing = "4K"
        c.loopAdapter = "owner/repo:mlx/default_t3"
        c.lora = "/tmp/lora"
        c.strictThinkingMode = .on
        c.pleFileCacheMode = .auto
        c.expertFileCache = true
        c.draftModel = "owner/draft"
        c.gpuShare = 75
        let m = SettingsModel(config: c)
        XCTAssertEqual(m.maxConcurrentRequests, 6)
        XCTAssertEqual(m.samplingDefaults, "top_k=4096")
        XCTAssertEqual(m.activations, "bf16")
        XCTAssertEqual(m.verifyRows, "all")
        XCTAssertEqual(m.cachedStates, "exact")
        XCTAssertTrue(m.recalibrateANE)
        XCTAssertEqual(m.weights, "auto")
        XCTAssertEqual(m.shutdownTimeout, 10)
        XCTAssertEqual(m.cacheHistorySpacing, "4K")
        XCTAssertEqual(m.loopAdapter, "owner/repo:mlx/default_t3")
        XCTAssertEqual(m.lora, "/tmp/lora")
        XCTAssertEqual(m.strictThinkingMode, .on)
        XCTAssertEqual(m.pleFileCacheMode, .auto)
        XCTAssertTrue(m.expertFileCache)
        XCTAssertEqual(m.draftModel, "owner/draft")
        XCTAssertEqual(m.gpuShare, 75)
        let out = m.asConfig
        XCTAssertEqual(out.maxConcurrentRequests, 6)
        XCTAssertEqual(out.samplingDefaults, "top_k=4096")
        XCTAssertEqual(out.activations, "bf16")
        XCTAssertEqual(out.verifyRows, "all")
        XCTAssertEqual(out.cachedStates, "exact")
        XCTAssertTrue(out.recalibrateANE)
        XCTAssertEqual(out.weights, "auto")
        XCTAssertEqual(out.shutdownTimeout, 10)
        XCTAssertEqual(out.cacheHistorySpacing, "4K")
        XCTAssertEqual(out.loopAdapter, "owner/repo:mlx/default_t3")
        XCTAssertEqual(out.lora, "/tmp/lora")
        XCTAssertEqual(out.strictThinkingMode, .on)
        XCTAssertEqual(out.pleFileCacheMode, .auto)
        XCTAssertTrue(out.expertFileCache)
        XCTAssertEqual(out.draftModel, "owner/draft")
        XCTAssertEqual(out.gpuShare, 75)
    }

    /// The splash 1.8.1 fields open at their defaults (both modes off, no
    /// share, no adapter), carry through a Save, and land back on the
    /// defaults after "Reset to defaults".
    func testEnergyModeAndLoRAFields() {
        let d = SettingsModel(config: .default)
        XCTAssertEqual(d.strictThinkingMode, .off)
        XCTAssertEqual(d.pleFileCacheMode, .off)
        XCTAssertNil(d.gpuShare)
        XCTAssertEqual(d.lora, "")
        // Reset lands on the same defaults.
        d.strictThinkingMode = .on
        d.pleFileCacheMode = .auto
        d.gpuShare = 50
        d.lora = "/tmp/x"
        d.resetToDefaults()
        XCTAssertEqual(d.strictThinkingMode, .off)
        XCTAssertEqual(d.pleFileCacheMode, .off)
        XCTAssertNil(d.gpuShare)
        XCTAssertEqual(d.lora, "")
        // A whitespace-only adapter is the blank default: no flag.
        d.lora = "   "
        XCTAssertNil(d.asConfig.lora)

        // A hand-edited share the Energy mode picker doesn't offer snaps
        // to the nearest offered one (60 → 50, 90 → 100); an offered one
        // is kept, and nil (the server's default) stays itself.
        var between = SplashConfig.default
        between.gpuShare = 60
        XCTAssertEqual(SettingsModel(config: between).gpuShare, 50)
        between.gpuShare = 90
        XCTAssertEqual(SettingsModel(config: between).gpuShare, 100)
        between.gpuShare = 75
        XCTAssertEqual(SettingsModel(config: between).gpuShare, 75)
        between.gpuShare = nil
        XCTAssertNil(SettingsModel(config: between).gpuShare)
    }

    func testNewFlagFieldsDefaultsNormalizeToNil() {
        let m = SettingsModel(config: SplashConfig.default)
        XCTAssertNil(m.maxConcurrentRequests)
        XCTAssertEqual(m.activations, "auto")
        XCTAssertEqual(m.verifyRows, "auto")
        XCTAssertEqual(m.cachedStates, "int8")
        XCTAssertFalse(m.recalibrateANE)
        XCTAssertEqual(m.weights, "original")
        XCTAssertNil(m.shutdownTimeout)
        XCTAssertEqual(m.cacheHistorySpacing, "")
        XCTAssertEqual(m.loopAdapter, "")
        XCTAssertEqual(m.strictThinkingMode, .off)
        XCTAssertEqual(m.pleFileCacheMode, .off)
        XCTAssertNil(m.gpuShare)
        XCTAssertEqual(m.lora, "")
        let out = m.asConfig
        XCTAssertNil(out.maxConcurrentRequests)
        XCTAssertNil(out.samplingDefaults)
        XCTAssertNil(out.activations)
        XCTAssertNil(out.verifyRows)
        XCTAssertNil(out.cachedStates)
        XCTAssertFalse(out.recalibrateANE)
        XCTAssertNil(out.weights)
        XCTAssertNil(out.shutdownTimeout)
        XCTAssertNil(out.cacheHistorySpacing)
        XCTAssertNil(out.loopAdapter)
        XCTAssertEqual(out.strictThinkingMode, .off)
        XCTAssertEqual(out.pleFileCacheMode, .off)
        XCTAssertNil(out.gpuShare)
        XCTAssertNil(out.lora)
        // Whitespace-only is the blank default: no flag either.
        m.cacheHistorySpacing = "  "
        XCTAssertNil(m.asConfig.cacheHistorySpacing)
        m.loopAdapter = "  "
        XCTAssertNil(m.asConfig.loopAdapter)
        m.lora = "  "
        XCTAssertNil(m.asConfig.lora)
        // Reset lands on the same defaults.
        m.maxConcurrentRequests = 2
        m.samplingDefaults = "temperature=1"
        m.activations = "bf16"
        m.verifyRows = "all"
        m.cachedStates = "exact"
        m.recalibrateANE = true
        m.weights = "auto"
        m.shutdownTimeout = 10
        m.cacheHistorySpacing = "4K"
        m.loopAdapter = "owner/repo:mlx/default_t3"
        m.lora = "/tmp/lora"
        m.strictThinkingMode = .on
        m.pleFileCacheMode = .auto
        m.gpuShare = 50
        m.resetToDefaults()
        let reset = m.asConfig
        XCTAssertNil(reset.maxConcurrentRequests)
        XCTAssertNil(reset.samplingDefaults)
        XCTAssertNil(reset.activations)
        XCTAssertNil(reset.verifyRows)
        XCTAssertNil(reset.cachedStates)
        XCTAssertFalse(reset.recalibrateANE)
        XCTAssertNil(reset.weights)
        XCTAssertNil(reset.shutdownTimeout)
        XCTAssertNil(reset.cacheHistorySpacing)
        XCTAssertNil(reset.loopAdapter)
        XCTAssertNil(reset.lora)
        XCTAssertEqual(reset.strictThinkingMode, .off)
        XCTAssertEqual(reset.pleFileCacheMode, .off)
        XCTAssertNil(reset.gpuShare)
    }

    /// A hand-edited config file can carry values the pickers don't offer;
    /// the form snaps them to the nearest offered one so a tag always
    /// matches and no invalid value survives to the serve line.
    func testPickerValuesSnapToOffered() {
        var c = SplashConfig.default
        c.shutdownTimeout = 7    // offered: 0, 5 (default), 10, 15
        c.weights = "bf16"       // offered: original, auto
        let m = SettingsModel(config: c)
        XCTAssertNil(m.shutdownTimeout)   // 7 snaps to 5 = the default
        XCTAssertEqual(m.weights, "original")
        var near = SplashConfig.default
        near.shutdownTimeout = 8
        XCTAssertEqual(SettingsModel(config: near).shutdownTimeout, 10)
    }

    /// --sampling-default accepts only the server's seven sampling fields
    /// with a numeric value; anything else blocks Save.
    func testSamplingDefaultsValidation() {
        for good in ["", "  ", "temperature=0.7",
                     "temperature=0.7 top_p=0.9",
                     "top_k=4096 min_p=0.1",
                     "repetition_penalty=1.05"] {
            settings.samplingDefaults = good
            XCTAssertNil(settings.samplingDefaultsError,
                         "expected no error for \(good.debugDescription)")
            settings.port = "8081"
            settings.model = "owner/repo"
            XCTAssertTrue(settings.isValid, "Save must pass for \(good.debugDescription)")
        }
        for bad in ["temperature", "temperature=", "temperature=fast",
                    "speed=1", "top_k", "=1"] {
            settings.samplingDefaults = bad
            XCTAssertNotNil(settings.samplingDefaultsError,
                            "expected an error for \(bad.debugDescription)")
            XCTAssertFalse(settings.isValid, "Save must be blocked for \(bad.debugDescription)")
        }
    }

    /// The Concurrency limit picker offers 1 through 24 on any Mac and
    /// 32, 48 and 64 only past 36 GB (each lane costs memory for its
    /// states and arenas); a hand-edited persisted value the list doesn't
    /// offer keeps a matching tag, and the list stays sorted and
    /// duplicate-free.
    func testConcurrencyChoices() {
        let small = SettingsModel.concurrencyChoices(macMemoryGB: 16, current: nil)
        XCTAssertEqual(small, Array(1...8) + [12, 16, 24])
        let large = SettingsModel.concurrencyChoices(macMemoryGB: 64, current: nil)
        XCTAssertEqual(large, Array(1...8) + [12, 16, 24, 32, 48, 64])
        // The 36 GB threshold is exclusive, as splash's own app's is.
        XCTAssertFalse(SettingsModel.concurrencyChoices(macMemoryGB: 36, current: nil)
            .contains(32))
        XCTAssertTrue(SettingsModel.concurrencyChoices(macMemoryGB: 37, current: nil)
            .contains(32))
        // A hand-edited value outside the list keeps its tag.
        XCTAssertEqual(SettingsModel.concurrencyChoices(macMemoryGB: 16, current: 20),
                       Array(1...8) + [12, 16, 20, 24])
        // An offered value is neither duplicated nor reordered.
        XCTAssertEqual(SettingsModel.concurrencyChoices(macMemoryGB: 64, current: 32),
                       large)
        XCTAssertEqual(SettingsModel.concurrencyChoices(macMemoryGB: 16, current: 4),
                       small)
    }

    /// The Prompt step time field validates like the port's: blank is the
    /// server's 500 ms default, a whole 1–30000 passes and carries through
    /// a Save, and anything else blocks Save.
    func testDecodeGapValidationAndRoundTrip() {
        for good in ["", "  ", "250", " 500 ", "1", "30000"] {
            settings.decodeGap = good
            XCTAssertNil(settings.decodeGapError,
                         "expected no error for \(good.debugDescription)")
        }
        for bad in ["0", "30001", "-5", "abc", "12 34", "2.5"] {
            settings.decodeGap = bad
            XCTAssertNotNil(settings.decodeGapError,
                            "expected an error for \(bad.debugDescription)")
            XCTAssertFalse(settings.isValid,
                           "Save must be blocked for \(bad.debugDescription)")
        }
        // Blank is the default: no flag; a typed value carries through.
        settings.decodeGap = ""
        XCTAssertNil(settings.asConfig.decodeGap)
        settings.decodeGap = "  250  "
        XCTAssertEqual(settings.asConfig.decodeGap, 250)

        // A saved step time opens in the field and lands back on the
        // blank default after "Reset to defaults".
        var c = SplashConfig.default
        c.decodeGap = 250
        let m = SettingsModel(config: c)
        XCTAssertEqual(m.decodeGap, "250")
        XCTAssertEqual(m.asConfig.decodeGap, 250)
        m.decodeGap = "1000"
        m.resetToDefaults()
        XCTAssertEqual(m.decodeGap, "")
        XCTAssertNil(m.asConfig.decodeGap)
    }
}
