import XCTest
@testable import SplashMenuBar

final class SettingsModelTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // The API key lives in the Keychain in production; these tests
        // read an empty in-memory one, never the real store.
        APIKeyStore.override = .some(nil)
    }

    override func tearDown() {
        APIKeyStore.override = nil
        super.tearDown()
    }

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

    /// The Loop adapter picker's choice is derived from the stored string, so
    /// a config an older app wrote — or a hand-edited one — opens on the row
    /// it means, and picking a row writes the string `--loop-adapter` takes.
    func testLoopAdapterChoiceDeriveAndApply() {
        // Blank is Off; either published adapter is its preset.
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.derive(""), .off)
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.derive("   "), .off)
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.derive(
            SettingsModel.LoopAdapterChoice.twoPasses), .two)
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.derive(
            SettingsModel.LoopAdapterChoice.threePasses), .three)
        // Anything else is Custom, text and all.
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.derive("/tmp/loop"), .custom)
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.derive("OWNER/REPO:FOLDER"), .custom)
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.derive(
            "OWNER/REPO:mlx/default_t4"), .custom)

        // Each choice writes the value the flag takes: Off clears it, the
        // presets write their published path, Custom keeps the field's text.
        XCTAssertNil(SettingsModel.LoopAdapterChoice.off.storedValue("/tmp/loop"))
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.two.storedValue(""),
                       SettingsModel.LoopAdapterChoice.twoPasses)
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.three.storedValue(""),
                       SettingsModel.LoopAdapterChoice.threePasses)
        XCTAssertEqual(SettingsModel.LoopAdapterChoice.custom.storedValue("  /tmp/l  "),
                       "/tmp/l")
        XCTAssertNil(SettingsModel.LoopAdapterChoice.custom.storedValue("   "))

        // A stored config opens on the right row and lands back on the same
        // string; choosing Custom keeps what was typed rather than wiping it,
        // and Custom -> preset -> Custom comes back with the text intact.
        var c = SplashConfig.default
        c.loopAdapter = "/tmp/loop"
        let m = SettingsModel(config: c)
        XCTAssertEqual(m.loopAdapterChoice, .custom)
        XCTAssertEqual(m.loopAdapter, "/tmp/loop")
        XCTAssertEqual(m.asConfig.loopAdapter, "/tmp/loop")
        m.loopAdapterChoice = .three
        XCTAssertEqual(m.asConfig.loopAdapter, SettingsModel.LoopAdapterChoice.threePasses)
        m.loopAdapterChoice = .custom
        XCTAssertEqual(m.loopAdapter, "/tmp/loop")
        XCTAssertEqual(m.asConfig.loopAdapter, "/tmp/loop")
        m.loopAdapterChoice = .off
        XCTAssertNil(m.asConfig.loopAdapter)
    }

    /// The Loop adapter picker is for Qwen4-35B-A3B alone: on another model
    /// the form disables it and says so, without touching the stored value.
    func testLoopAdapterPickerIsQwen4Only() {
        let qwen = SettingsModel(config: .default)
        qwen.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
        XCTAssertTrue(SplashModels.takesNVFP4KV(qwen.modelID))
        let other = SettingsModel(config: .default)
        other.model = "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M"
        XCTAssertFalse(SplashModels.takesNVFP4KV(other.modelID))
        // The gating reads the model in the field, not a stored copy, and
        // switching to another model leaves the chosen adapter alone.
        qwen.loopAdapterChoice = .two
        qwen.model = "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M"
        XCTAssertFalse(SplashModels.takesNVFP4KV(qwen.modelID))
        XCTAssertEqual(qwen.asConfig.loopAdapter, SettingsModel.LoopAdapterChoice.twoPasses)
        qwen.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
        XCTAssertTrue(SplashModels.takesNVFP4KV(qwen.modelID))
        XCTAssertEqual(qwen.asConfig.loopAdapter, SettingsModel.LoopAdapterChoice.twoPasses)
    }

    /// The Thinking budget picker derives from the stored count the same way:
    /// nil is No cap, an offered count is its preset, and any other positive
    /// count is Custom showing that count.
    func testThinkingBudgetChoiceDeriveAndApply() {
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.derive(nil), .noCap)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.derive(0), .noCap)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.derive(-1), .noCap)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.derive(1024), .k1024)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.derive(4096), .k4096)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.derive(16384), .k16384)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.derive(8192), .custom)

        XCTAssertNil(SettingsModel.ThinkingBudgetChoice.noCap.storedValue(8192))
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.k1024.storedValue(nil), 1024)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.k4096.storedValue(nil), 4096)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.k16384.storedValue(nil), 16384)
        XCTAssertEqual(SettingsModel.ThinkingBudgetChoice.custom.storedValue(8192), 8192)
        XCTAssertNil(SettingsModel.ThinkingBudgetChoice.custom.storedValue(nil))

        // A saved budget opens in the field and on its row, and lands back on
        // the same count; a hand-edited 8192 opens on Custom with it shown.
        var c = SplashConfig.default
        c.thinkingTokenBudget = 4096
        let m = SettingsModel(config: c)
        XCTAssertEqual(m.thinkingBudgetChoice, .k4096)
        XCTAssertEqual(m.thinkingBudgetField, "4096")
        XCTAssertEqual(m.asConfig.thinkingTokenBudget, 4096)
        m.thinkingBudgetChoice = .custom
        m.thinkingBudgetField = "8192"
        XCTAssertEqual(m.asConfig.thinkingTokenBudget, 8192)
        m.thinkingBudgetChoice = .noCap
        XCTAssertNil(m.asConfig.thinkingTokenBudget)

        var odd = SplashConfig.default
        odd.thinkingTokenBudget = 8192
        let o = SettingsModel(config: odd)
        XCTAssertEqual(o.thinkingBudgetChoice, .custom)
        XCTAssertEqual(o.thinkingBudgetField, "8192")
        XCTAssertEqual(o.asConfig.thinkingTokenBudget, 8192)
    }

    /// The Thinking budget's Custom field validates like the Prompt step
    /// time's: blank is the server's default (no cap), a positive whole
    /// number carries through, and anything else blocks Save.
    func testThinkingBudgetValidation() {
        for good in ["", "  ", "1", "8192", " 4096 "] {
            settings.thinkingBudgetChoice = .custom
            settings.thinkingBudgetField = good
            XCTAssertNil(settings.thinkingBudgetError,
                         "expected no error for \(good.debugDescription)")
        }
        for bad in ["0", "-5", "abc", "2.5", "12 34"] {
            settings.thinkingBudgetChoice = .custom
            settings.thinkingBudgetField = bad
            XCTAssertNotNil(settings.thinkingBudgetError,
                            "expected an error for \(bad.debugDescription)")
            XCTAssertFalse(settings.isValid,
                           "Save must be blocked for \(bad.debugDescription)")
        }
        // A preset ignores what the Custom field holds — and so does Save:
        // the field is hidden then, so what is left in it must not block it.
        settings.thinkingBudgetChoice = .k1024
        settings.thinkingBudgetField = "abc"
        XCTAssertEqual(settings.asConfig.thinkingTokenBudget, 1024)
        XCTAssertNil(settings.thinkingBudgetError,
                     "a hidden Custom field must not show an error")
        XCTAssertTrue(settings.isValid, "a hidden Custom field must not block Save")
        settings.thinkingBudgetChoice = .noCap
        XCTAssertNil(settings.thinkingBudgetError)
        XCTAssertTrue(settings.isValid)
        // Reset lands on the default: no cap, empty field.
        settings.thinkingBudgetChoice = .custom
        settings.thinkingBudgetField = "8192"
        settings.resetToDefaults()
        XCTAssertEqual(settings.thinkingBudgetChoice, .noCap)
        XCTAssertEqual(settings.thinkingBudgetField, "")
        XCTAssertNil(settings.asConfig.thinkingTokenBudget)
    }

    // MARK: - API key, extra arguments, LAN access, per-model fields

    func testExtraArgumentsValidation() {
        settings.port = "8081"
        settings.model = "owner/repo"
        settings.extraArgs = "--offline --queue-size 64"
        XCTAssertNil(settings.extraArgsError)
        XCTAssertTrue(settings.isValid)
        // The app's own flags may not be carried: they would override
        // the generated command line (splash takes the last occurrence).
        for bad in ["--model x", "--port 1", "--api-key k", "--host 0.0.0.0",
                    "--model=x", "--offline --host=1.2.3.4"] {
            settings.extraArgs = bad
            XCTAssertNotNil(settings.extraArgsError, "expected an error for \(bad)")
            XCTAssertFalse(settings.isValid)
        }
        settings.extraArgs = ""
        XCTAssertNil(settings.extraArgsError)
        XCTAssertTrue(settings.isValid)
    }

    func testAPIKeyValidation() {
        settings.port = "8081"
        settings.model = "owner/repo"
        settings.apiKey = ""
        XCTAssertNil(settings.apiKeyError)
        XCTAssertTrue(settings.isValid)
        settings.apiKey = "sk-123_abc"
        XCTAssertNil(settings.apiKeyError)
        XCTAssertTrue(settings.isValid)
        // splash refuses a start with a key holding anything but visible
        // ASCII — no spaces, no control characters, nothing non-ASCII.
        for bad in ["has space", "tab\tkey", "café", "emoji😀"] {
            settings.apiKey = bad
            XCTAssertNotNil(settings.apiKeyError, "expected an error for \(bad)")
            XCTAssertFalse(settings.isValid)
        }
    }

    func testLANAccessNeedsAnAPIKey() {
        settings.port = "8081"
        settings.model = "owner/repo"
        settings.apiKey = ""
        settings.lanAccess = false
        XCTAssertNil(settings.networkError)
        // splash serves plain HTTP: the network choice needs a key.
        settings.lanAccess = true
        XCTAssertNotNil(settings.networkError)
        XCTAssertFalse(settings.isValid)
        settings.apiKey = "k"
        XCTAssertNil(settings.networkError)
        XCTAssertTrue(settings.isValid)
    }

    func testAPIKeyComesFromTheKeychainStore() {
        APIKeyStore.override = .some("stored-key")
        let m = SettingsModel(config: .default)
        XCTAssertEqual(m.apiKey, "stored-key")
        XCTAssertFalse(m.apiKeyIsBlank)
        m.apiKey = "   "
        XCTAssertTrue(m.apiKeyIsBlank)
        // A blank key blocks nothing by itself…
        m.lanAccess = false
        XCTAssertTrue(m.isValid)
        // …but the LAN toggle needs one.
        m.lanAccess = true
        XCTAssertFalse(m.isValid)
    }

    func testNewServerFieldsRoundTripIntoTheConfig() {
        settings.port = "8081"
        settings.model = "owner/repo"
        settings.extraArgs = "  --offline  "
        settings.lanAccess = true
        settings.allowedHosts = " a.local , b.local "
        let c = settings.asConfig
        XCTAssertEqual(c.extraArgs, "--offline")
        XCTAssertTrue(c.lanAccess)
        XCTAssertEqual(c.allowedHosts, "a.local , b.local")
    }

    func testPerModelFieldsFollowTheModelField() {
        var c = SplashConfig.default
        c.model = "model-a"
        c.draftModel = "draft-a"
        c.lora = "/lora/a"
        c.extraArgs = "--offline"
        // What a saved file carries after the migration: the current
        // model's values under it, and another model's of its own.
        c.modelOverrides["model-a"] = SplashConfig.ModelOverride(draftModel: "draft-a",
                                                                 lora: "/lora/a",
                                                                 extraArgs: "--offline")
        c.modelOverrides["model-b"] = SplashConfig.ModelOverride(draftModel: "draft-b")
        let m = SettingsModel(config: c)
        XCTAssertEqual(m.draftModel, "draft-a")

        m.model = "model-b"   // The swap sink fires.
        XCTAssertEqual(m.draftModel, "draft-b")
        XCTAssertEqual(m.lora, "")
        XCTAssertEqual(m.extraArgs, "")

        let out = m.asConfig
        XCTAssertEqual(out.model, "model-b")
        XCTAssertEqual(out.draftModel, "draft-b")
        // The outgoing model keeps its values…
        XCTAssertEqual(out.modelOverrides["model-a"]?.draftModel, "draft-a")
        XCTAssertEqual(out.modelOverrides["model-a"]?.lora, "/lora/a")
        XCTAssertEqual(out.modelOverrides["model-a"]?.extraArgs, "--offline")
        // …and the incoming one's are stored under it unchanged.
        XCTAssertEqual(out.modelOverrides["model-b"]?.draftModel, "draft-b")
    }

    func testTransientCustomIdsNeverReachTheFile() {
        let m = SettingsModel(config: .default)
        m.model = "partial"          // A custom id typed part-way.
        m.draftModel = "typed"       // The fields belong to "partial" now.
        m.model = "final-model"      // The id completes elsewhere.
        let out = m.asConfig
        XCTAssertEqual(out.model, "final-model")
        XCTAssertNil(out.modelOverrides["partial"],
                     "a half-typed id must not be stored")
        XCTAssertNil(out.modelOverrides["final-model"])
    }
}
