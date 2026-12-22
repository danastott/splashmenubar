import Foundation
import CommonCrypto

/// A .dmg release asset from GitHub: where to download it from, its size
/// (for the free-space check), and its expected sha256 (nil = the release
/// carries no digest; the installer refuses an unverified image).
struct DmgAsset: Equatable {
    let name: String
    let url: URL
    let size: Int64?
    let sha256: String?
}

/// A release's identity and .dmg assets, as the GitHub `releases/latest`
/// API reports them.
struct GitHubRelease: Equatable {
    let version: String
    let assets: [DmgAsset]
    /// The release's SHA256SUMS manifest, when it publishes one: the
    /// fallback that vouches for images whose .dmg assets carry no
    /// per-asset digest. Kept out of `assets`, which holds only .dmg files.
    var checksumsURL: URL?

    /// The first asset whose name matches `names` in the order given, with
    /// `@V` standing for the release's version (e.g. "Splash-@V.dmg",
    /// then "Splash.dmg").
    func asset(named names: [String]) -> DmgAsset? {
        for name in names {
            let resolved = name.replacingOccurrences(of: "@V", with: version)
            if let asset = assets.first(where: { $0.name == resolved }) {
                return asset
            }
        }
        return nil
    }
}

/// One DMG install run: download → verify sha256 → mount at a private
/// mount point → validate the payload (bundle id, version, OS floor, code
/// signature) → stage a copy inside the destination (quarantine stripped)
/// → swap it in atomically → unmount. The previous install is removed only
/// after the staged copy verifies and is in place, and restored if the swap
/// fails; a cancel or failure leaves the working install intact.
///
/// `onLine` and `onProgress` are called on the main thread; `cancel()`
/// stops the download, and the run fails with `.cancelled` at the next
/// checkpoint.
@MainActor
final class DmgInstall {
    enum Failure: Error {
        /// The release carries no checksum; installing unverified is refused.
        case unverified
        case download(String)
        /// The image's sha256 didn't match the release's (expected, actual).
        case checksumMismatch(String, String)
        case notEnoughSpace
        case destinationNotWritable
        case payloadMissing
        case bundleIDMismatch(String)
        case versionMismatch(String, String)
        case osFloor(String, String)
        case signatureFailed
        case mountFailed(String)
        case stageFailed(String)
        case cancelled
    }

    // Benign races by design: `cancel()` may land between checkpoints; the
    // next one notices, and URLSessionDownloadTask.cancel is thread-safe.
    nonisolated(unsafe) private var cancelled = false
    nonisolated(unsafe) private var downloadTask: URLSessionDownloadTask?
    /// True once the new bundle is in place (the swap completed), so a
    /// cancel landing mid-swap reports the install's success instead of a
    /// false cancel.
    nonisolated(unsafe) private(set) var swapCompleted = false

    nonisolated init() {}

    /// Cancels the download (if in flight); a process step already running
    /// finishes, and the run fails with `.cancelled` at the next checkpoint.
    nonisolated func cancel() {
        cancelled = true
        downloadTask?.cancel()
    }

    func run(asset: DmgAsset,
             payloadApp: String,
             destination: URL,
             expectedVersion: String,
             bundleID: String,
             beforeSwap: (@Sendable () async -> Void)? = nil,
             onLine: @escaping (String) -> Void,
             onProgress: @escaping @Sendable (Double, Int64, Int64) -> Void) async throws {
        let fm = FileManager.default
        guard asset.sha256 != nil else { throw Failure.unverified }
        guard !cancelled else { throw Failure.cancelled }
        try checkDestination(destination)
        try await checkSpace(for: asset, at: destination, payloadApp: payloadApp)

        // Everything lives in a private temp dir and goes away at the end.
        let work = fm.temporaryDirectory
            .appendingPathComponent("dmg-install-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let dmg = work.appendingPathComponent("image.dmg")
        let mount = work.appendingPathComponent("mnt")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        let staging = destination
            .appendingPathComponent(".\(payloadApp).staging-\(UUID().uuidString)")
        defer {
            try? fm.removeItem(at: staging)
            // Detach and the temp cleanup run off the main actor: hdiutil
            // can block on a busy volume, and the work-dir removal must
            // wait for the detach to let go of the mount point.
            Task.detached {
                Self.detach(mount)
                try? FileManager.default.removeItem(at: work)
            }
        }

        onLine(String(format: String(localized: "Downloading %@…"), asset.name))
        try await download(asset.url, to: dmg, onProgress: onProgress)
        guard !cancelled else { throw Failure.cancelled }

        onLine(String(localized: "Verifying the download…"))
        let actual = try await Self.hash(dmg)
        guard actual.lowercased() == asset.sha256!.lowercased() else {
            throw Failure.checksumMismatch(asset.sha256!.lowercased(), actual)
        }
        guard !cancelled else { throw Failure.cancelled }

        onLine(String(localized: "Mounting the disk image…"))
        try await Task.detached(priority: .userInitiated) {
            try Self.mountImage(dmg, at: mount)
        }.value
        guard !cancelled else { throw Failure.cancelled }

        onLine(String(format: String(localized: "Checking %@ inside the image…"), payloadApp))
        let payload = mount.appendingPathComponent(payloadApp)
        try await Task.detached(priority: .userInitiated) {
            try Self.validate(payload: payload,
                              expectedVersion: expectedVersion,
                              bundleID: bundleID)
        }.value
        guard !cancelled else { throw Failure.cancelled }

        // The caller stops anything that reads from the bundle it is about
        // to replace (a server the app started from it), so the swap can't
        // race a lazy resource read.
        if let beforeSwap { await beforeSwap() }
        guard !cancelled else { throw Failure.cancelled }

        onLine(String(format: String(localized: "Installing %@ to %@"),
                      payloadApp, destination.path))
        try await Task.detached(priority: .userInitiated) {
            try Self.stageAndSwap(payload: payload, staging: staging,
                                  destination: destination, payloadApp: payloadApp,
                                  expectedVersion: expectedVersion)
        }.value
        swapCompleted = true

        onLine(String(localized: "Removing the disk image…"))
    }

    // MARK: - Steps (the blocking ones run detached)

    private func checkDestination(_ destination: URL) throws {
        let fm = FileManager.default
        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
        guard fm.isWritableFile(atPath: destination.path) else {
            throw Failure.destinationNotWritable
        }
    }

    func checkSpace(for asset: DmgAsset, at destination: URL,
                    payloadApp: String) async throws {
        guard let size = asset.size, size > 0 else { return }
        // Peak use: the image, a staged copy (a UDZO image unpacks to
        // roughly 3× its size), and the existing install, kept until the
        // swap — measured when present.
        let needed = size * 4
        let existing: Int64? = await Task.detached(priority: .utility) {
            Self.directorySize(destination.appendingPathComponent(payloadApp))
        }.value
        let total = needed + (existing ?? 0)
        let free: Int64? = await Task.detached(priority: .utility) {
            let values = try? destination.resourceValues(
                forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values?.volumeAvailableCapacityForImportantUsage
        }.value
        guard let free, free > total else { throw Failure.notEnoughSpace }
        // The download, its mount point and the hash all live in the temp
        // dir, which may be a different volume from the destination; the
        // image itself has to fit there. The destination check above is
        // the larger requirement when both share a volume.
        let tempFree: Int64? = await Task.detached(priority: .utility) {
            let values = try? FileManager.default.temporaryDirectory
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values?.volumeAvailableCapacityForImportantUsage
        }.value
        guard let tempFree, tempFree > size else { throw Failure.notEnoughSpace }
    }

    /// The total size of regular files under `url` (0 when absent).
    nonisolated static func directorySize(_ url: URL) -> Int64 {
        guard let entries = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        else { return 0 }
        var total: Int64 = 0
        for case let entry as URL in entries {
            let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }

    private func download(_ url: URL, to file: URL,
                          onProgress: @escaping @Sendable (Double, Int64, Int64) -> Void) async throws {
        let delegate = DownloadDelegate()
        delegate.destination = file
        // The delegate must be attached at session creation: a session
        // built without one never delivers the download callbacks, and
        // the continuation below would never resume.
        let session = URLSession(configuration: .ephemeral,
                                 delegate: delegate,
                                 delegateQueue: nil)
        let task = session.downloadTask(with: url)
        downloadTask = task
        delegate.onProgress = { frac, written, total in
            DispatchQueue.main.async { onProgress(frac, written, total) }
        }
        let result: Result<Void, Error> = await withCheckedContinuation { cont in
            delegate.onFinish = { cont.resume(returning: $0) }
            task.resume()
        }
        session.finishTasksAndInvalidate()
        switch result {
        case .failure(let error):
            if cancelled || (error as? URLError)?.code == .cancelled {
                throw Failure.cancelled
            }
            throw Failure.download(error.localizedDescription)
        case .success:
            break
        }
    }

    /// Bridges URLSession's delegate download to one result. The finished
    /// file is moved out of the system temp location inside
    /// `didFinishDownloadingTo` (it is deleted the moment that returns).
    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
        var destination = URL(fileURLWithPath: "/dev/null")
        var onProgress: @Sendable (Double, Int64, Int64) -> Void = { _, _, _ in }
        var onFinish: (Result<Void, Error>) -> Void = { _ in }
        private var finished = false

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            let total = max(totalBytesExpectedToWrite, 1)
            onProgress(Double(totalBytesWritten) / Double(total),
                       totalBytesWritten, totalBytesExpectedToWrite)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            do {
                // The destination is a fresh temp path and normally absent;
                // removeItem throws when there is nothing to remove.
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
                finish(.success(()))
            } catch {
                finish(.failure(error))
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            // On success didFinishDownloadingTo has already finished the run.
            if let error { finish(.failure(error)) }
        }

        private func finish(_ result: Result<Void, Error>) {
            guard !finished else { return }
            finished = true
            onFinish(result)
        }
    }

    /// Streaming sha256 of a file, lowercase hex.
    nonisolated static func hash(_ file: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var context = CC_SHA256_CTX()
            CC_SHA256_Init(&context)
            while true {
                let data = handle.readData(ofLength: 1 << 20)
                if data.isEmpty { break }
                data.withUnsafeBytes { raw in
                    _ = CC_SHA256_Update(&context, raw.baseAddress, CC_LONG(raw.count))
                }
            }
            var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            CC_SHA256_Final(&digest, &context)
            return digest.map { String(format: "%02x", $0) }.joined()
        }.value
    }

    /// Mounts read-only at a private mount point (never /Volumes/Splash,
    /// which may be taken by another mount).
    nonisolated private static func mountImage(_ dmg: URL, at mount: URL) throws {
        let (code, out) = run("/usr/bin/hdiutil",
                              ["attach", "-nobrowse", "-readonly",
                               "-mountpoint", mount.path, dmg.path])
        guard code == 0 else {
            throw Failure.mountFailed(out.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Validates the payload before anything is touched: a real (non-symlink)
    /// directory, the expected bundle id, the release's version, the OS
    /// floor, and a passing code signature — for splash payloads the
    /// vendor's signing team specifically (see `splashSigningTeamID`).
    nonisolated static func validate(payload: URL,
                                 expectedVersion: String,
                                 bundleID: String) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: payload.path, isDirectory: &isDir), isDir.boolValue else {
            throw Failure.payloadMissing
        }
        // Fail closed: an unreadable symlink flag must refuse the payload,
        // not let a symlink through on the error path.
        guard let linkValues = try? payload.resourceValues(forKeys: [.isSymbolicLinkKey]),
              linkValues.isSymbolicLink != true else {
            throw Failure.payloadMissing
        }
        guard let plist = NSDictionary(contentsOf: payload
                .appendingPathComponent("Contents/Info.plist")) else {
            throw Failure.payloadMissing
        }
        guard let found = plist["CFBundleIdentifier"] as? String, found == bundleID else {
            throw Failure.bundleIDMismatch((plist["CFBundleIdentifier"] as? String) ?? "<missing>")
        }
        let version = payloadVersion(payload) ?? ""
        guard version == expectedVersion else {
            throw Failure.versionMismatch(expectedVersion, version)
        }
        if let floor = plist["LSMinimumSystemVersion"] as? String,
           !osSatisfies(floor) {
            throw Failure.osFloor(floor, currentOSString())
        }
        let (code, _) = run("/usr/bin/codesign",
                            ["--verify", "--deep", "--strict", payload.path])
        guard code == 0 else { throw Failure.signatureFailed }
        // Verify passes for ANY intact signature — ad-hoc and self-signed
        // included — so splash payloads are additionally held to the
        // vendor's signing team: a tampered image signed by anyone else is
        // refused even if its checksum matched a compromised release. The
        // app's own self-update is ad-hoc signed by design (see the
        // Makefile) and is exempt.
        if bundleID == "ai.inco.splash" {
            let (_, teamOut) = run("/usr/bin/codesign", ["-dvvv", payload.path])
            guard teamIdentifier(of: teamOut) == splashSigningTeamID else {
                throw Failure.signatureFailed
            }
        }
    }

    /// The signing team of splash's Developer ID releases ("Developer ID
    /// Application: Jian Chen", incoai). Verified against the 1.7.8
    /// install, which the DMG flow installs byte-for-byte — its signature
    /// is the release artifact's. If the vendor ever rotates certificates,
    /// splash installs fail closed with `.signatureFailed` until this is
    /// updated.
    nonisolated static let splashSigningTeamID = "469L22547Q"

    /// The Team Identifier `codesign -dvvv` reports, nil for ad-hoc or
    /// unsigned payloads ("TeamIdentifier=not set", or no such line).
    nonisolated static func teamIdentifier(of codesignOutput: String) -> String? {
        let prefix = "TeamIdentifier="
        for line in codesignOutput.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(prefix) else { continue }
            let value = String(trimmed.dropFirst(prefix.count))
            return value.isEmpty || value == "not set" ? nil : value
        }
        return nil
    }

    /// Stages a verified copy inside the destination (quarantine stripped
    /// and re-checked), then swaps it in atomically; the old install is
    /// removed only after the new one is in place, and restored if the swap
    /// fails.
    nonisolated static func stageAndSwap(payload: URL, staging: URL,
                                     destination: URL, payloadApp: String,
                                     expectedVersion: String) throws {
        let fm = FileManager.default
        let (code, out) = run("/usr/bin/ditto", [payload.path, staging.path])
        guard code == 0 else {
            throw Failure.stageFailed(out.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        // A downloaded copy can carry the quarantine xattr even though it
        // is signed and notarized; stripping it keeps Gatekeeper from
        // blocking the first launch.
        _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staging.path])
        guard payloadVersion(staging) == expectedVersion else {
            throw Failure.stageFailed("the staged copy reports a different version")
        }
        let (rc, _) = run("/usr/bin/codesign",
                          ["--verify", "--deep", "--strict", staging.path])
        guard rc == 0 else { throw Failure.signatureFailed }

        let target = destination.appendingPathComponent(payloadApp)
        // A fixed backup name: a crash between the two moves leaves an
        // orphan the next install prunes (a per-run name would accumulate
        // an undiscoverable copy per crash).
        let backup = destination.appendingPathComponent(".\(payloadApp).old")
        try? fm.removeItem(at: backup)
        if fm.fileExists(atPath: target.path) {
            do { try fm.moveItem(at: target, to: backup) }
            catch { throw Failure.stageFailed(error.localizedDescription) }
        }
        do {
            try fm.moveItem(at: staging, to: target)
        } catch {
            if fm.fileExists(atPath: backup.path) {
                try? fm.moveItem(at: backup, to: target)
            }
            throw Failure.stageFailed(error.localizedDescription)
        }
        try? fm.removeItem(at: backup)
    }

    /// Unmounts the image; -force covers a busy mount.
    nonisolated static func detach(_ mount: URL) {
        _ = run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path])
        _ = run("/usr/bin/hdiutil", ["detach", "-force", mount.path])
    }

    /// Runs a tool synchronously, returning its exit status and combined
    /// output. Output sizes here (hdiutil/ditto/xattr/codesign) stay far
    /// below the pipe buffer, so reading before waiting can't deadlock.
    nonisolated private static func run(_ launchPath: String, _ arguments: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = arguments
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /// The version of an app bundle's server stack: its release.json's,
    /// else the bundle's CFBundleShortVersionString.
    nonisolated static func payloadVersion(_ app: URL) -> String? {
        if let data = try? Data(contentsOf: app
                .appendingPathComponent("Contents/Resources/splash/release.json")),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let v = obj["version"] as? String, !v.isEmpty {
            return v
        }
        let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        return plist?["CFBundleShortVersionString"] as? String
    }

    /// Whether the running macOS satisfies an LSMinimumSystemVersion
    /// ("26.4.1"), compared on all three components.
    nonisolated static func osSatisfies(_ floor: String) -> Bool {
        let parts = floor.split(separator: ".").prefix(3).compactMap { Int($0) }
        guard let major = parts.first else { return true }
        let minor = parts.count > 1 ? parts[1] : 0
        let patch = parts.count > 2 ? parts[2] : 0
        let running = ProcessInfo.processInfo.operatingSystemVersion
        return running.majorVersion > major
            || (running.majorVersion == major && running.minorVersion > minor)
            || (running.majorVersion == major && running.minorVersion == minor
                && running.patchVersion >= patch)
    }

    nonisolated static func currentOSString() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}
