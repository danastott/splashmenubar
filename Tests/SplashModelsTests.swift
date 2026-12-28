import XCTest
@testable import SplashMenuBar

final class SplashModelsTests: XCTestCase {
    func testGgufVariantSingleFile() {
        XCTAssertEqual(SplashModels.ggufVariant("Qwen3.8-27B-UD-Q4_K_M.gguf"), "UD-Q4_K_M")
        XCTAssertEqual(SplashModels.ggufVariant("Flint-Q2_0.gguf"), "Q2_0")
        XCTAssertEqual(SplashModels.ggufVariant("Ternary-Bonsai-2-27B-PQ2_0.gguf"), "PQ2_0")
        // MXFP8 joins MXFP4/NVFP4 as a recognized quant tag, suffix included.
        XCTAssertEqual(SplashModels.ggufVariant("Qwen4-35B-A3B-MXFP8.gguf"), "MXFP8")
        XCTAssertEqual(SplashModels.ggufVariant("model-MXFP8_DEFAULT.gguf"), "MXFP8_DEFAULT")
        XCTAssertEqual(SplashModels.ggufVariant("model-MXFP4.gguf"), "MXFP4")
    }

    func testGgufVariantSplitFolder() {
        // Split files live in one folder named after the quant.
        XCTAssertEqual(
            SplashModels.ggufVariant("UD-Q4_K_XL/model-00001-of-00003.gguf"), "UD-Q4_K_XL")
    }

    func testGgufVariantNonQuantFolderFallsBackToFileName() {
        // A plain subdirectory is not a quant tag.
        XCTAssertNil(SplashModels.ggufVariant("subdir/model.gguf"))
        XCTAssertEqual(SplashModels.ggufVariant("subdir/model-UD-Q4_K_M.gguf"),
                       "UD-Q4_K_M")
        // A generic split file under a plain folder has no variant.
        XCTAssertNil(SplashModels.ggufVariant(
            "somewhere/model-00001-of-00003.gguf"))
        XCTAssertEqual(SplashModels.ggufVariant("INT4-Q4_K/model.gguf"), "INT4-Q4_K")
    }

    func testGgufVariantNoneForMmprojOrPlain() {
        XCTAssertNil(SplashModels.ggufVariant("mmproj-Qwen3.8-27B-UD-Q4_K_M.gguf"))
        XCTAssertNil(SplashModels.ggufVariant("model.gguf"))
        // The prefix guards hold for the new tag too.
        XCTAssertNil(SplashModels.ggufVariant("mmproj-MXFP8.gguf"))
    }

    func testGgufVariantNoneForDraftsAndImatrix() {
        // The Inkling repo root and dspark/ folder carry llama.cpp
        // speculative-decoding drafts, not model quantizations.
        XCTAssertNil(SplashModels.ggufVariant("dspark-Inkling-2-Mini-Q8_0.gguf"))
        XCTAssertNil(SplashModels.ggufVariant("dspark-Inkling-2-Mini-Q8_0_Old.gguf"))
        XCTAssertNil(SplashModels.ggufVariant("dspark/dspark-Inkling-2-Mini-BF16.gguf"))
        // Qwen's MTP draft sits in a folder named after it.
        XCTAssertNil(SplashModels.ggufVariant("MTP/mtp-Qwen3.8-27B-Q4_0.gguf"))
        // imatrix files fail the quant regex, but the prefix guards them.
        XCTAssertNil(SplashModels.ggufVariant("imatrix_unsloth.gguf"))
    }

    func testCompleteGGUFVariantsSkipsNonModelFiles() {
        let files: [(path: String, size: Int64)] = [
            ("Inkling-2-Mini-UD-Q4_K_M.gguf", 16_000),
            ("mmproj-BF16.gguf", 640),
            ("dspark-Inkling-2-Mini-Q8_0.gguf", 500),
            ("dspark/dspark-Inkling-2-Mini-BF16.gguf", 648),
        ]
        XCTAssertEqual(ModelCache.completeGGUFVariants(files), ["UD-Q4_K_M"])
    }

    func testSplitComplete() {
        XCTAssertTrue(SplashModels.splitComplete([]))
        XCTAssertTrue(SplashModels.splitComplete(["a.gguf"]))
        XCTAssertTrue(SplashModels.splitComplete([
            "m/model-00001-of-00003.gguf",
            "m/model-00002-of-00003.gguf",
            "m/model-00003-of-00003.gguf",
        ]))
        // Missing part 2 of 3.
        XCTAssertFalse(SplashModels.splitComplete([
            "m/model-00001-of-00003.gguf",
            "m/model-00003-of-00003.gguf",
        ]))
    }

    func testSplitCompletePerBaseNameAndTotal() {
        // A complete 3-part set does not cover a 2-part set's missing
        // part, whichever order the paths arrive in.
        XCTAssertFalse(SplashModels.splitComplete([
            "m/model-00001-of-00002.gguf",
            "m/model-00001-of-00003.gguf",
            "m/model-00002-of-00003.gguf",
            "m/model-00003-of-00003.gguf",
        ]))
        XCTAssertTrue(SplashModels.splitComplete([
            "m/model-00001-of-00002.gguf",
            "m/model-00002-of-00002.gguf",
            "m/model-00001-of-00003.gguf",
            "m/model-00002-of-00003.gguf",
            "m/model-00003-of-00003.gguf",
        ]))
        // Different base names are separate sets too.
        XCTAssertFalse(SplashModels.splitComplete([
            "m/a-00001-of-00003.gguf",
            "m/a-00002-of-00003.gguf",
            "m/a-00003-of-00003.gguf",
            "m/b-00001-of-00002.gguf",
        ]))
    }

    func testParseModelId() {
        let (repo, variant) = SplashModels.parse("owner/repo:UD-Q4_K_M")
        XCTAssertEqual(repo, "owner/repo")
        XCTAssertEqual(variant, "UD-Q4_K_M")
        let plain = SplashModels.parse("owner/repo")
        XCTAssertEqual(plain.repo, "owner/repo")
        XCTAssertNil(plain.variant)
    }

    func testParseSuggestedModels() {
        let tsv = """
        # The models Splash suggests, best first.
        unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M\tQwen3.8-27B\t36\t21\tStrongest at this size, slower
        mlx-community/Qwen3.8-27B-4bit\tQwen3.8-27B\t36\t20\tStrongest at this size, slower

        owner/broken-row
        """
        let models = SplashModels.parseSuggestedModels(tsv)
        XCTAssertEqual(models.count, 2)
        let gguf = models[0]
        XCTAssertEqual(gguf.id, "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M")
        XCTAssertEqual(gguf.label, "Qwen3.8-27B · GGUF UD-Q4_K_M")
        XCTAssertEqual(gguf.minMemoryGB, 36)
        XCTAssertEqual(gguf.downloadGB, 21)
        XCTAssertEqual(gguf.about, "Strongest at this size, slower")
        let mlx = models[1]
        XCTAssertEqual(mlx.id, "mlx-community/Qwen3.8-27B-4bit")
        XCTAssertEqual(mlx.label, "Qwen3.8-27B · MLX 4-bit")
        XCTAssertEqual(mlx.minMemoryGB, 36)
        XCTAssertEqual(mlx.downloadGB, 20)
    }

    func testParseSuggestedModelsSkipsMalformed() {
        XCTAssertEqual(SplashModels.parseSuggestedModels("").isEmpty, true)
        XCTAssertEqual(SplashModels.parseSuggestedModels("# only a comment\n").isEmpty, true)
        let models = SplashModels.parseSuggestedModels("a/b\tName\t8\t4\n")
        XCTAssertEqual(models.isEmpty, true)
    }

    func testFallbackCatalogIncludesQwen4() {
        let ids = SplashModels.fallbackCatalog.map(\.id)
        XCTAssertTrue(ids.contains("unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"))
        XCTAssertTrue(ids.contains("mlx-community/Qwen4-35B-A3B-4bit"))
        // Qwen4 is the newest family, so it leads the list.
        XCTAssertEqual(SplashModels.fallbackCatalog.first?.id,
                       "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M")
    }

    /// Models splash serves but doesn't suggest (oQh v2, NVFP4/MXFP4
    /// checkpoints, other GGUFs) are offered once each, after the suggested
    /// models.
    func testOfferedAppendsSupplementalModelsAfterCatalog() {
        let offered = SplashModels.offered
        let ids = offered.map { $0.id.lowercased() }
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(offered.prefix(SplashModels.catalog.count).map(\.id),
                       SplashModels.catalog.map(\.id))
        for id in ["Jundot/Qwen4-35B-A3B-oQ3h-mtp",
                   "RadixArk/Qwen4-35B-A3B-NVFP4",
                   "ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF:Q4_K_S",
                   "nvidia/Qwen3.8-27B-NVFP4",
                   "unsloth/Qwen3.8-27B-NVFP4",
                   "RedHatAI/Qwen3.8-27B-MXFP4",
                   "cdiamond/Qwen3.8-27B-iMatrix-NVFP4-MTP-GGUF",
                   "unsloth/Qwen3.6-35B-A3B-GGUF:BF16",
                   "nvidia/Qwen3.6-35B-A3B-NVFP4",
                   "unsloth/Qwen3.6-35B-A3B-NVFP4",
                   "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-Coder-GGUF:IQ1_M",
                   "mlx-community/Inkling-2-Mini-oQ4e-mtp",
                   "ddalcu/Inkling-2-Mini-MLX-8bit"] {
            XCTAssertTrue(ids.contains(id.lowercased()), "missing \(id)")
        }
        XCTAssertTrue(SplashModels.takesNVFP4KV("Jundot/Qwen4-35B-A3B-oQ3h-mtp"))
    }

    /// A GGUF repository's only model is selected without a variant, so
    /// it's downloaded when its root GGUF is cached; a vision projector
    /// alone doesn't count.
    func testVariantlessGGUFRepoDownloadDetection() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmenubar-models-\(UUID().uuidString)")
        let previous = ProcessInfo.processInfo.environment["HF_HUB_CACHE"]
        defer {
            try? FileManager.default.removeItem(at: dir)
            if let previous { setenv("HF_HUB_CACHE", previous, 1) } else { unsetenv("HF_HUB_CACHE") }
        }
        setenv("HF_HUB_CACHE", dir.path, 1)
        let snap = dir.appendingPathComponent("models--o--m-GGUF/snapshots/abc")
        try FileManager.default.createDirectory(at: snap, withIntermediateDirectories: true)
        try Data([1]).write(to: snap.appendingPathComponent("mmproj-F16.gguf"))
        XCTAssertNil(SplashModels.downloadedSize("o/m-GGUF"))
        try Data([1, 2, 3]).write(to: snap.appendingPathComponent("m-NVFP4-MTP.gguf"))
        XCTAssertEqual(SplashModels.downloadedSize("o/m-GGUF"), 3)
        XCTAssertEqual(SplashModels.cachedCommit(for: "o/m-GGUF"), "abc")
    }

    /// A config.json in a *GGUF repo does not displace GGUF completeness:
    /// the GGUF files present still drive downloadedSize/cachedCommit.
    func testVariantlessGGUFRepoWithConfigJSON() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmenubar-models-\(UUID().uuidString)")
        let previous = ProcessInfo.processInfo.environment["HF_HUB_CACHE"]
        defer {
            try? FileManager.default.removeItem(at: dir)
            if let previous { setenv("HF_HUB_CACHE", previous, 1) } else { unsetenv("HF_HUB_CACHE") }
        }
        setenv("HF_HUB_CACHE", dir.path, 1)
        let snap = dir.appendingPathComponent("models--o--m-GGUF/snapshots/abc")
        try FileManager.default.createDirectory(at: snap, withIntermediateDirectories: true)
        try Data([1]).write(to: snap.appendingPathComponent("config.json"))
        try Data([1, 2, 3]).write(to: snap.appendingPathComponent("m-NVFP4-MTP.gguf"))
        XCTAssertEqual(SplashModels.downloadedSize("o/m-GGUF"), 3)
        XCTAssertEqual(SplashModels.cachedCommit(for: "o/m-GGUF"), "abc")
    }

    func testFallbackCatalogIncludesTernaryBonsai25() {
        let ids = SplashModels.fallbackCatalog.map(\.id)
        XCTAssertTrue(ids.contains("prism-ml/Ternary-Bonsai-2.5-27B-GGUF:PQ2_0"))
        // splash 1.8.1's suggested-models list dropped the older Bonsai 2.
        XCTAssertFalse(ids.contains("prism-ml/Ternary-Bonsai-2-27B-gguf:PQ2_0"))
    }

    /// The 1.8.1 list's additions: the smaller Qwen3.6 variant, the
    /// IQ3_XXS 27B, Flash-Next's IQ3_S and MLX builds, and flint-mixed.
    func testFallbackCatalogTracksSplash181Additions() {
        let ids = SplashModels.fallbackCatalog.map(\.id)
        for id in ["unsloth/Qwen3.6-35B-A3B-GGUF:UD-Q2_K_XL",
                   "unsloth/Qwen3.8-27B-GGUF:UD-IQ3_XXS",
                   "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF:IQ3_S",
                   "mlx-community/Qwen3.8-Flash-Next-4bit",
                   "mlx-community/flint-mixed-3-4bit"] {
            XCTAssertTrue(ids.contains(id), "missing \(id)")
        }
    }

    /// The 1.9.0 list's additions: Qwen4's smaller UD-Q2_K_XL, Meta's
    /// Muse Glimmer 1.5 30B GGUF, and Inkling-2-Mini's UD-Q2_K_XL. No ID
    /// repeats, whatever the case.
    func testFallbackCatalogTracksSplash190Additions() {
        let ids = SplashModels.fallbackCatalog.map(\.id)
        for id in ["unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL",
                   "meta-models/Muse-Glimmer-1.5-30B-GGUF:INT4-Q4_K",
                   "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL"] {
            XCTAssertTrue(ids.contains(id), "missing \(id)")
        }
        let lowered = ids.map { $0.lowercased() }
        XCTAssertEqual(Set(lowered).count, lowered.count)
    }

    /// Mistral 5 Nano's three builds, in the order splash 1.9.3's
    /// suggested-models.tsv lists them.
    private let mistralIDs = [
        "mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp",
        "ISTA-DASLab/NemoChonk-Nano-95B-A7B-Preview-GSQ-RCO-GGUF:IQ3_XXS",
        "unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF:UD-IQ2_XXS",
    ]

    /// The 1.9.3 list's additions: Mistral 5 Nano's three builds, offered
    /// by the fallback catalog and carrying the labels
    /// `parseSuggestedModels` gives the same three TSV rows.
    func testFallbackCatalogTracksSplash193Additions() {
        let ids = SplashModels.fallbackCatalog.map(\.id)
        for id in mistralIDs {
            XCTAssertTrue(ids.contains(id), "missing \(id)")
        }
        // Same order the 1.9.3 TSV lists them in.
        XCTAssertEqual(ids.suffix(3).map { $0.lowercased() },
                       mistralIDs.map { $0.lowercased() })
        let labels = Dictionary(uniqueKeysWithValues:
            SplashModels.fallbackCatalog.map { ($0.id.lowercased(), $0.label) })
        for id in mistralIDs {
            XCTAssertEqual(labels[id.lowercased()],
                           SplashModels.parseSuggestedModels(tsvRow(id)).first?.label,
                           "\(id) is labelled like its TSV row")
        }
    }

    /// The three Mistral 5 Nano rows of splash 1.9.3's
    /// `suggested-models.tsv`, verbatim.
    private func tsvRow(_ id: String) -> String {
        switch id {
        case "mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp":
            return "\(id)\tMistral-5-Nano\t96\t60\tText and images"
        case "ISTA-DASLab/NemoChonk-Nano-95B-A7B-Preview-GSQ-RCO-GGUF:IQ3_XXS":
            return "\(id)\tMistral-5-Nano\t48\t42\tText and images"
        default:
            return "\(id)\tMistral-5-Nano\t36\t31\tText and images"
        }
    }

    /// With no splash installed the catalog is the fallback, so the
    /// picker's choices offer Mistral 5 Nano (splash 1.9.3+ serves it).
    func testMistral5NanoOfferedWithoutSplashInstalled() throws {
        let empty = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmenubar-empty-\(UUID().uuidString)",
                                   isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let previousPath = SplashInstaller.searchPathOverride
        let previousRoots = SplashInstaller.appBundleRoots
        defer {
            SplashInstaller.searchPathOverride = previousPath
            SplashInstaller.appBundleRoots = previousRoots
            try? FileManager.default.removeItem(at: empty)
        }
        SplashInstaller.searchPathOverride = [empty.path]
        SplashInstaller.appBundleRoots = [empty]
        XCTAssertNil(SplashModels.suggestedModelsURL())
        XCTAssertEqual(SplashModels.catalog, SplashModels.fallbackCatalog)
        let choices = SplashModels.choices().map { $0.id.lowercased() }
        for id in mistralIDs {
            XCTAssertTrue(choices.contains(id.lowercased()), "choices miss \(id)")
        }
    }

    /// Muse Glimmer's checkpoints the suggested list doesn't carry — the
    /// release's BF16 repository and mlx-community's 4-bit conversion —
    /// are offered once each.
    func testMuseGlimmerSupplementalModelsOffered() {
        let ids = SplashModels.offered.map { $0.id.lowercased() }
        for id in ["meta-models/Muse-Glimmer-1.5-30B",
                   "mlx-community/Muse-Glimmer-1.5-30B-MLX-4bit"] {
            XCTAssertTrue(ids.contains(id.lowercased()), "missing \(id)")
        }
    }

    /// splash 1.9.1's 4-bit KV is Muse Glimmer 1.5's alone, GGUF or checkpoint.
    func testTakesQ4KVIsMuseGlimmerOnly() {
        XCTAssertTrue(SplashModels.takesQ4KV("meta-models/Muse-Glimmer-1.5-30B-GGUF:INT4-Q4_K"))
        XCTAssertTrue(SplashModels.takesQ4KV("meta-models/Muse-Glimmer-1.5-30B"))
        XCTAssertTrue(SplashModels.takesQ4KV("mlx-community/Muse-Glimmer-1.5-30B-MLX-4bit"))
        XCTAssertFalse(SplashModels.takesQ4KV("unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"))
        XCTAssertFalse(SplashModels.takesQ4KV("unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M"))
    }

    /// The 4-bit KV is Qwen4-35B-A3B's alone: splash 1.9.0's Muse Glimmer
    /// refuses the format like every other model.
    func testTakesNVFP4KVIsQwen4Only() {
        XCTAssertTrue(SplashModels.takesNVFP4KV("unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"))
        XCTAssertTrue(SplashModels.takesNVFP4KV("unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"))
        XCTAssertTrue(SplashModels.takesNVFP4KV("mlx-community/Qwen4-35B-A3B-4bit"))
        XCTAssertFalse(SplashModels.takesNVFP4KV("meta-models/Muse-Glimmer-1.5-30B-GGUF:INT4-Q4_K"))
        XCTAssertFalse(SplashModels.takesNVFP4KV("meta-models/Muse-Glimmer-1.5-30B"))
        XCTAssertFalse(SplashModels.takesNVFP4KV("mlx-community/Muse-Glimmer-1.5-30B-MLX-4bit"))
    }
}
