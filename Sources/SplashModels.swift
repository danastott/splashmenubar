import Foundation

/// A model splash can serve, as given to `--model`.
struct KnownModel: Hashable, Identifiable {
    /// `OWNER/REPO[:VARIANT]`.
    let id: String
    /// Short menu label, e.g. "Qwen3.8-27B · GGUF UD-Q4_K_M".
    let label: String
    /// Smallest Mac memory in GB the variant is meant for (splash's
    /// suggested-models.tsv), if known.
    var minMemoryGB: Int? = nil
    /// Download size in GB: the model, its draft, and its vision projector.
    var downloadGB: Int? = nil
    /// Few words for choosing among the models; shared by a model's variants.
    var about: String? = nil
}

/// The supported model families from splash's README, plus what's already in
/// the Hugging Face cache, which is where splash downloads models.
enum SplashModels {
    /// The models to offer, best first. Read from `suggested-models.tsv`
    /// shipped with the installed splash (splash's own desktop app does the
    /// same), so the list tracks splash's releases; the hardcoded table
    /// below is the fallback when splash isn't installed or the file is
    /// missing.
    static var catalog: [KnownModel] {
        tsvCache.catalog() ?? fallbackCatalog
    }

    /// Models splash serves (its README and docs/models.md) that its
    /// suggested-models.tsv doesn't list, so the picker would otherwise show
    /// them only after they were downloaded some other way. Sizes and memory
    /// are unknown to splash, so they're left unset.
    static let supplementalModels: [KnownModel] = [
        // splash 1.8.2+: Qwen4-35B-A3B oQh v2 checkpoints, served straight
        // from the Hub repository (docs/models.md#oqh-v2).
        .init(id: "Jundot/Qwen4-35B-A3B-oQ3h-mtp", label: "Qwen4-35B-A3B · MLX oQ3h",
              about: "Qwen4-35B-A3B oQh v2 (splash 1.8.2+)"),
        // Qwen4-35B-A3B: ISTA-DASLab's GSQ-RCO GGUFs (the other variants of
        // the repository appear once downloaded), RadixArk's NVFP4.
        .init(id: "ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF:Q4_K_S",
              label: "Qwen4-35B-A3B · GGUF GSQ-RCO Q4_K_S",
              about: "Qwen4-35B-A3B, ISTA-DASLab GSQ-RCO quantization"),
        .init(id: "ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF:IQ3_S",
              label: "Qwen4-35B-A3B · GGUF GSQ-RCO IQ3_S",
              about: "Qwen4-35B-A3B, ISTA-DASLab GSQ-RCO quantization"),
        .init(id: "RadixArk/Qwen4-35B-A3B-NVFP4", label: "Qwen4-35B-A3B · NVFP4",
              about: "Qwen4-35B-A3B, RadixArk NVFP4 experts"),
        // Qwen3.8-27B.
        .init(id: "nvidia/Qwen3.8-27B-NVFP4", label: "Qwen3.8 27B · NVFP4",
              about: "Qwen3.8-27B, NVIDIA Model Optimizer NVFP4"),
        .init(id: "unsloth/Qwen3.8-27B-NVFP4", label: "Qwen3.8 27B · NVFP4 (Unsloth)",
              about: "Qwen3.8-27B, compressed-tensors NVFP4"),
        .init(id: "RedHatAI/Qwen3.8-27B-MXFP4", label: "Qwen3.8 27B · MXFP4",
              about: "Qwen3.8-27B, compressed-tensors MXFP4"),
        // A repository's only GGUF takes no variant.
        .init(id: "cdiamond/Qwen3.8-27B-iMatrix-NVFP4-MTP-GGUF",
              label: "Qwen3.8 27B · GGUF NVFP4 (iMatrix, MTP)",
              about: "Qwen3.8-27B, llama.cpp NVFP4 GGUF"),
        // Qwen3.6-35B-A3B.
        .init(id: "unsloth/Qwen3.6-35B-A3B-GGUF:BF16", label: "Qwen3.6 35B-A3B · GGUF BF16",
              about: "Qwen3.6-35B-A3B at 16-bit, largest download"),
        .init(id: "nvidia/Qwen3.6-35B-A3B-NVFP4", label: "Qwen3.6 35B-A3B · NVFP4",
              about: "Qwen3.6-35B-A3B, NVIDIA Model Optimizer NVFP4"),
        .init(id: "unsloth/Qwen3.6-35B-A3B-NVFP4", label: "Qwen3.6 35B-A3B · NVFP4 (Unsloth)",
              about: "Qwen3.6-35B-A3B, compressed-tensors NVFP4"),
        // Muse Glimmer 1.5 30B: the release's own BF16 repository and
        // mlx-community's 4-bit conversion (docs/models.md's Muse Glimmer's
        // checkpoints); the suggested-models list already offers its GGUF
        // repository's INT4-Q4_K. The docs name no other checkpoint by its
        // full Hub ID.
        .init(id: "meta-models/Muse-Glimmer-1.5-30B", label: "Muse Glimmer 1.5 30B · BF16",
              about: "Muse Glimmer 1.5 30B, publisher's BF16 release"),
        .init(id: "mlx-community/Muse-Glimmer-1.5-30B-MLX-4bit",
              label: "Muse Glimmer 1.5 30B · MLX 4-bit",
              about: "Muse Glimmer 1.5 30B, MLX 4-bit conversion"),
        // Qwen3.8-Flash-Next.
        .init(id: "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-Coder-GGUF:IQ1_M",
              label: "Qwen3.8 Flash-Next Coder · GGUF IQ1_M",
              about: "Flash-Next pruned to 256 experts"),
        // Inkling-2-Mini.
        .init(id: "mlx-community/Inkling-2-Mini-oQ4e-mtp", label: "Inkling-2-Mini · MLX oQ4e",
              about: "Inkling-2-Mini, oMLX oQ conversion"),
        .init(id: "ddalcu/Inkling-2-Mini-MLX-8bit", label: "Inkling-2-Mini · MLX 8-bit",
              about: "Inkling-2-Mini, 8-bit MLX conversion"),
    ]

    /// The picker's models: splash's suggested list, then the supplemental
    /// ones it doesn't already contain.
    static var offered: [KnownModel] {
        let base = catalog
        let have = Set(base.map { $0.id.lowercased() })
        return base + supplementalModels.filter { !have.contains($0.id.lowercased()) }
    }

    /// Every model the picker lists — splash's suggested ones, the
    /// supplemental ones and `extras` found in the cache — sorted by the ID
    /// the picker shows (case-insensitive, numbers compared numerically).
    /// The picker's sections filter this list, so each stays in that order.
    static func choices(extras: [KnownModel] = []) -> [KnownModel] {
        var seen = Set<String>()
        let all = (catalog + supplementalModels + extras)
            .filter { seen.insert($0.id.lowercased()).inserted }
        return all.sorted {
            $0.id.compare($1.id, options: [.caseInsensitive, .numeric]) == .orderedAscending
        }
    }

    /// Whether splash itself suggests `id` (it's in `suggested-models.tsv`).
    static func isSuggested(_ id: String) -> Bool {
        catalog.contains { $0.id.caseInsensitiveCompare(id) == .orderedSame }
    }

    /// Caches the parsed TSV per (path, mtime): an in-app install of splash
    /// changes which file answers, and the picker must see it without a
    /// relaunch.
    private static let tsvCache = TsvCatalogCache()

    /// One recommended GGUF / MLX build per supported family
    /// (https://github.com/incoai/splash#models), as of splash 1.9.3's
    /// suggested-models list.
    static let fallbackCatalog: [KnownModel] = [
        .init(id: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M", label: "Qwen4-35B-A3B · GGUF UD-Q4_K_M"),
        .init(id: "mlx-community/Qwen4-35B-A3B-4bit", label: "Qwen4-35B-A3B · MLX 4-bit"),
        .init(id: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", label: "Qwen4-35B-A3B · GGUF UD-Q2_K_XL"),
        .init(id: "unsloth/Qwen3.6-35B-A3B-GGUF:UD-Q4_K_M", label: "Qwen3.6 35B-A3B · GGUF UD-Q4_K_M"),
        .init(id: "mlx-community/Qwen3.6-35B-A3B-4bit", label: "Qwen3.6 35B-A3B · MLX 4-bit"),
        .init(id: "unsloth/Qwen3.6-35B-A3B-GGUF:UD-Q2_K_XL", label: "Qwen3.6 35B-A3B · GGUF UD-Q2_K_XL"),
        .init(id: "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M", label: "Qwen3.8 27B · GGUF UD-Q4_K_M"),
        .init(id: "mlx-community/Qwen3.8-27B-4bit", label: "Qwen3.8 27B · MLX 4-bit"),
        .init(id: "unsloth/Qwen3.8-27B-GGUF:UD-IQ3_XXS", label: "Qwen3.8 27B · GGUF UD-IQ3_XXS"),
        .init(id: "meta-models/Muse-Glimmer-1.5-30B-GGUF:INT4-Q4_K",
              label: "Muse Glimmer 1.5 30B · GGUF INT4-Q4_K"),
        .init(id: "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF:IQ3_S", label: "Qwen3.8 Flash-Next · GGUF IQ3_S"),
        .init(id: "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF:Q2_0", label: "Qwen3.8 Flash-Next · GGUF Q2_0"),
        .init(id: "mlx-community/Qwen3.8-Flash-Next-4bit", label: "Qwen3.8 Flash-Next · MLX 4-bit"),
        .init(id: "unsloth/flint-GGUF:UD-Q4_K_XL", label: "Flint · GGUF UD-Q4_K_XL"),
        .init(id: "mlx-community/flint-mixed-3-4bit", label: "Flint · MLX 4-bit"),
        .init(id: "unsloth/Inkling-2-Mini-GGUF:UD-Q4_K_M", label: "Inkling-2-Mini · GGUF UD-Q4_K_M"),
        .init(id: "mlx-community/Inkling-2-Mini-4bit", label: "Inkling-2-Mini · MLX 4-bit"),
        .init(id: "unsloth/Inkling-2-Mini-GGUF:UD-IQ3_XXS", label: "Inkling-2-Mini · GGUF UD-IQ3_XXS"),
        .init(id: "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL", label: "Inkling-2-Mini · GGUF UD-Q2_K_XL"),
        .init(id: "unsloth/Ornith-1.5-122B-GGUF:UD-Q4_K_XL", label: "Ornith 1.5 122B · GGUF UD-Q4_K_XL"),
        .init(id: "ornith-ai/Ornith-1.5-122B-MLX-4bit", label: "Ornith 1.5 122B · MLX 4-bit"),
        .init(id: "prism-ml/Ternary-Bonsai-2.5-27B-GGUF:PQ2_0", label: "Ternary Bonsai 2.5 27B · GGUF PQ2_0"),
        // Mistral 5 Nano (splash 1.9.3+): text and images. It reasons at
        // low, high or max (default high) and cannot turn reasoning off.
        // The labels match what `parseSuggestedModels` gives the same
        // three TSV rows (a variant names a GGUF; the MLX repo's name is
        // the family's).
        .init(id: "mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp",
              label: "Mistral-5-Nano · MLX"),
        .init(id: "ISTA-DASLab/NemoChonk-Nano-95B-A7B-Preview-GSQ-RCO-GGUF:IQ3_XXS",
              label: "Mistral-5-Nano · GGUF IQ3_XXS"),
        .init(id: "unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF:UD-IQ2_XXS",
              label: "Mistral-5-Nano · GGUF UD-IQ2_XXS"),
    ]

    /// A (path, mtime)-keyed cache of the parsed `suggested-models.tsv`.
    private final class TsvCatalogCache {
        private let lock = NSLock()
        private var key: String?
        private var value: [KnownModel]?

        func catalog() -> [KnownModel]? {
            lock.lock(); defer { lock.unlock() }
            guard let url = suggestedModelsURL() else {
                key = nil
                value = nil
                return nil
            }
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let cacheKey = "\(url.path)|\(mtime)"
            if let key, key == cacheKey { return value }
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  !text.isEmpty else {
                key = cacheKey
                value = nil
                return nil
            }
            let models = parseSuggestedModels(text)
            key = cacheKey
            value = models.isEmpty ? nil : models
            return value
        }
    }

    /// `suggested-models.tsv` ships inside the splash install, next to its
    /// launcher (`<install>/install/suggested-models.tsv`); nil when splash
    /// isn't installed or the file is missing (e.g. a pip install).
    static func suggestedModelsURL() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let splash = SplashInstaller.locate("splash") {
            let raw = URL(fileURLWithPath: splash)
            let resolved = raw.resolvingSymlinksInPath()
            // Homebrew: <root>/bin/splash → <root>/opt/splash/libexec/install/.
            let rawRoot = raw.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(rawRoot.appendingPathComponent(
                "opt/splash/libexec/install/suggested-models.tsv"))
            // <prefix>/bin/splash → <prefix>/libexec/install/: a Homebrew
            // Cellar version dir, or any prefix with bin/ and libexec/ as
            // siblings.
            let prefix = resolved.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(prefix.appendingPathComponent(
                "libexec/install/suggested-models.tsv"))
        }
        // The Splash.app (DMG) install ships the same file beside its
        // launcher; a missing CLI file doesn't hide it.
        if let bundle = SplashInstaller.appBundle() {
            candidates.append(bundle.appendingPathComponent(
                "Contents/Resources/splash/install/suggested-models.tsv"))
        }
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    /// Parses `suggested-models.tsv` lines:
    /// `MODEL<TAB>NAME<TAB>MEMORY<TAB>SIZE<TAB>ABOUT`, where MEMORY is the
    /// smallest Mac RAM in GB the variant is meant for and SIZE the download
    /// in whole GB. `#` comment lines and rows missing any of the five
    /// fields are skipped.
    static func parseSuggestedModels(_ text: String) -> [KnownModel] {
        var out: [KnownModel] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let s = line.trimmingCharacters(in: .whitespaces)
            guard !s.hasPrefix("#") else { continue }
            let f = s.components(separatedBy: "\t")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count >= 5, !f[0].isEmpty, !f[1].isEmpty else { continue }
            let (repo, variant) = parse(f[0])
            let label: String
            if let v = variant {
                label = "\(f[1]) · GGUF \(v)"
            } else if repo.lowercased().contains("mlx") {
                label = "\(f[1]) · MLX" + (f[0].lowercased().contains("4bit") ? " 4-bit" : "")
            } else {
                label = f[1]
            }
            out.append(.init(id: f[0], label: label,
                             minMemoryGB: Int(f[2]), downloadGB: Int(f[3]), about: f[4]))
        }
        return out
    }

    /// The Hugging Face hub cache: `HF_HUB_CACHE`, else `HF_HOME/hub`, else
    /// `~/.cache/huggingface/hub` (same lookup as splash and `hf`).
    static var cacheRoot: URL {
        let env = ProcessInfo.processInfo.environment
        if let v = env["HF_HUB_CACHE"], !v.isEmpty { return URL(fileURLWithPath: v) }
        if let v = env["HF_HOME"], !v.isEmpty {
            return URL(fileURLWithPath: v).appendingPathComponent("hub")
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".cache/huggingface/hub")
    }

    /// Splits `OWNER/REPO[:VARIANT]`.
    static func parse(_ id: String) -> (repo: String, variant: String?) {
        let t = id.trimmingCharacters(in: .whitespaces)
        guard let colon = t.firstIndex(of: ":") else { return (t, nil) }
        let variant = String(t[t.index(after: colon)...])
        return (String(t[..<colon]), variant.isEmpty ? nil : variant)
    }

    /// Whether `id` is a Qwen4-35B-A3B build — the model whose KV splash
    /// 1.8.0+ stores as NVFP4 (`--kv-format nvfp4`, the 4-bit KV the model
    /// was trained with, in about 0.58 times int8's memory). GGUF, MLX and
    /// looped builds of it count; Qwen3.8-Flash-Next, of the same
    /// architecture, was not trained for it, and splash refuses the format
    /// on it.
    static func takesNVFP4KV(_ id: String) -> Bool {
        id.lowercased().contains("qwen4-35b-a3b")
    }

    /// Whether `id` takes a looped adapter (`--loop-adapter`): Qwen4-35B-A3B's
    /// alone, like its 4-bit KV. splash refuses another model's start with
    /// one, so the flag stays off every other model's command line.
    static func takesLoopAdapter(_ id: String) -> Bool {
        takesNVFP4KV(id)
    }

    /// Whether `id` is a Muse Glimmer 1.5 build, the model whose KV splash
    /// 1.9.1+ can store as 4-bit (`--kv-format q4_gs32_zpf16`), from a GGUF
    /// or a checkpoint; other models refuse the format.
    static func takesQ4KV(_ id: String) -> Bool {
        id.lowercased().contains("muse-glimmer-1.5")
    }

    /// Scans the cache once: on-disk size of each downloaded model id, plus
    /// any other GGUF variants of the catalog's repos found there.
    static func scan() -> (sizes: [String: Int64], extras: [KnownModel]) {
        var sizes: [String: Int64] = [:]
        for m in offered {
            if let s = downloadedSize(m.id) { sizes[m.id] = s }
        }
        var extras: [KnownModel] = []
        let ggufRepos = Set(offered.compactMap { m -> String? in
            let p = parse(m.id)
            return p.variant == nil ? nil : p.repo
        })
        let known = Set(offered.map { $0.id.lowercased() })
        for repo in ggufRepos.sorted() {
            guard let snapshot = snapshotDirs(repo).first else { continue }
            var variants = Set<String>()
            for f in files(in: snapshot) where f.path.lowercased().hasSuffix(".gguf") {
                if let v = ggufVariant(f.path) { variants.insert(v) }
            }
            for v in variants.sorted() {
                let id = "\(repo):\(v)"
                guard !known.contains(id.lowercased()), let s = downloadedSize(id) else { continue }
                let family = offered.first { parse($0.id).repo == repo }
                let name = family?.label.components(separatedBy: " · ").first ?? repo
                extras.append(.init(id: id, label: "\(name) · GGUF \(v)", about: family?.about))
                sizes[id] = s
            }
        }
        return (sizes, extras)
    }

    /// The folder in the Hugging Face cache where `id`'s files live — the
    /// repo's newest snapshot (files appear in it as the download goes) — or
    /// nil when the repo isn't in the cache at all.
    static func storageURL(for id: String) -> URL? {
        let (repo, _) = parse(id)
        return snapshotDirs(repo).first
    }

    /// Bytes on disk if `id` is fully in the cache, else nil.
    static func downloadedSize(_ id: String) -> Int64? {
        completeSnapshot(for: id)?.size
    }

    /// The commit of the first snapshot holding `id` completely — the
    /// revision a pinned start passes to `--revision` — or nil when `id`
    /// isn't fully in the cache.
    static func cachedCommit(for id: String) -> String? {
        completeSnapshot(for: id)?.commit
    }

    /// The first (newest-first) snapshot of `id`'s repository that holds
    /// `id` completely: the snapshot's commit (its folder name) and bytes
    /// on disk; nil when none does. A GGUF needs every file of its variant
    /// (all parts of a split file); an MLX or other safetensors repo needs
    /// config.json and every shard its index lists.
    private static func completeSnapshot(for id: String)
        -> (commit: String, size: Int64)? {
        let (repo, variant) = parse(id)
        for snapshot in snapshotDirs(repo) {
            let all = files(in: snapshot)
            func safetensorsSize() -> Int64? {
                let names = Set(all.map(\.path))
                let weights = all.filter { $0.path.hasSuffix(".safetensors") }
                let shardsComplete =
                    indexShards(snapshot).map { names.isSuperset(of: $0) } ?? true
                return names.contains("config.json") && !weights.isEmpty
                    && shardsComplete
                    ? weights.reduce(0) { $0 + $1.size } : nil
            }
            let size: Int64?
            if let variant {
                let parts = all.filter {
                    $0.path.lowercased().hasSuffix(".gguf")
                        && ggufVariant($0.path)?.lowercased() == variant.lowercased()
                }
                size = parts.isEmpty || !splitComplete(parts.map(\.path)) ? nil
                    : parts.reduce(0) { $0 + $1.size }
            } else if repo.lowercased().hasSuffix("gguf") {
                // A GGUF repository's only model, selected without a
                // variant. GGUF files present drive completeness on their
                // own, whether or not the repo also ships a config.json.
                let parts = all.filter {
                    $0.path.lowercased().hasSuffix(".gguf")
                        && !$0.path.split(separator: "/").contains { isNonModelGGUF(String($0)) }
                }
                size = parts.isEmpty ? safetensorsSize()
                    : (splitComplete(parts.map(\.path))
                        ? parts.reduce(0) { $0 + $1.size } : nil)
            } else {
                size = safetensorsSize()
            }
            if let size { return (snapshot.lastPathComponent, size) }
        }
        return nil
    }

    // MARK: - Helpers

    private static func repoDir(_ repo: String) -> URL? {
        let want = "models--" + repo.replacingOccurrences(of: "/", with: "--")
        let root = cacheRoot
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path),
              let hit = names.first(where: { $0.caseInsensitiveCompare(want) == .orderedSame })
        else { return nil }
        return root.appendingPathComponent(hit)
    }

    /// Snapshot folders, newest first.
    private static func snapshotDirs(_ repo: String) -> [URL] {
        guard let dir = repoDir(repo)?.appendingPathComponent("snapshots"),
              let items = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles])
        else { return [] }
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
    }

    /// Files in a snapshot whose symlinked blob actually exists, with paths
    /// relative to the snapshot and the blob's size.
    static func files(in snapshot: URL) -> [(path: String, size: Int64)] {
        guard let e = FileManager.default.enumerator(at: snapshot, includingPropertiesForKeys: nil)
        else { return [] }
        var out: [(String, Int64)] = []
        let base = snapshot.standardizedFileURL.path + "/"
        for case let url as URL in e {
            let resolved = url.resolvingSymlinksInPath()
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: resolved.path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular,
                  let size = (attrs[.size] as? NSNumber)?.int64Value, size > 0
            else { continue }
            let rel = url.standardizedFileURL.path.replacingOccurrences(of: base, with: "")
            out.append((rel, size))
        }
        return out
    }

    /// Prefixes of file names (or folder names) that are not model
    /// quantizations: vision projectors (`mmproj-*`), speculative-decoding
    /// drafts (`dspark-*` files, `MTP/` folders with `mtp-*` files),
    /// imatrix files, and the shared n-gram tables splash 1.8.0+ installs
    /// beside a split GGUF (`ngram/` in ISTA-DASLab's repositories,
    /// `engram/` in unsloth's).
    private static let nonModelGGUFPrefixes = ["mmproj", "dspark", "mtp", "imatrix",
                                               "ngram", "engram"]

    private static func isNonModelGGUF(_ name: String) -> Bool {
        let lower = name.lowercased()
        return nonModelGGUFPrefixes.contains { lower.hasPrefix($0) }
    }

    /// The quant tag of a GGUF path: its folder for split files kept in one
    /// (unsloth's `UD-Q4_K_XL/…-00001-of-00003.gguf`), else the trailing tag
    /// of the file name (`Qwen3.8-27B-UD-Q4_K_M.gguf` → `UD-Q4_K_M`).
    /// Vision projectors, drafts and imatrix files have none.
    static func ggufVariant(_ path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let file = parts.last,
              !parts.dropLast().contains(where: isNonModelGGUF),
              !isNonModelGGUF(file)
        else { return nil }
        if parts.count > 1, isQuantTag(parts[parts.count - 2]) {
            return parts[parts.count - 2]
        }
        var stem = String(file.dropLast(".gguf".count))
        if let r = stem.range(of: #"-\d{5}-of-\d{5}$"#, options: .regularExpression) {
            stem.removeSubrange(r)
        }
        let pattern = "(UD-)?" + quantTagCore + "$"
        guard let r = stem.range(of: pattern, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        return String(stem[r])
    }

    /// The quant tag shapes (`Q4_K_M`, `IQ2_XS`, `BF16`, `MXFP4_MOE`, …).
    private static let quantTagCore =
        #"(I?Q\d[A-Za-z0-9_]*|PQ\d_\d|TQ\d_\d|BF16|F16|F32|MXFP4[A-Za-z0-9_]*|MXFP8[A-Za-z0-9_]*|NVFP4[A-Za-z0-9_]*)"#

    /// Whether a folder name is itself a quant tag (the catalog's
    /// `INT4-Q4_K` included), so a split file's parent folder names its
    /// variant instead of any directory happening to contain the file.
    private static func isQuantTag(_ name: String) -> Bool {
        name.range(of: "^(UD-|INT\\d+-)?" + quantTagCore + "$",
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// True unless the paths are parts of a split GGUF with some missing.
    /// Completeness is per (base name, total) pair: one complete set does
    /// not cover a different total sharing the base name.
    static func splitComplete(_ paths: [String]) -> Bool {
        var groups: [String: (total: Int, seen: Set<Int>)] = [:]
        for p in paths {
            guard let r = p.range(of: #"-(\d{5})-of-(\d{5})\.gguf$"#, options: .regularExpression)
            else { continue }
            let nums = p[r].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            guard nums.count == 2, nums[1] > 0 else { return false }
            let key = "\(p[..<r.lowerBound])|\(nums[1])"
            var group = groups[key] ?? (total: nums[1], seen: [])
            group.seen.insert(nums[0])
            groups[key] = group
        }
        return groups.values.allSatisfy { group in
            group.seen.count == group.total
                && group.seen.allSatisfy { (1...group.total).contains($0) }
        }
    }

    /// Shard names from model.safetensors.index.json, if there is one.
    static func indexShards(_ snapshot: URL) -> Set<String>? {
        let index = snapshot.appendingPathComponent("model.safetensors.index.json")
        guard let data = try? Data(contentsOf: index),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let map = obj["weight_map"] as? [String: String]
        else { return nil }
        return Set(map.values)
    }
}
