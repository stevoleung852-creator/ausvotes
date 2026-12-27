import Foundation

/// Downloads updated data files from the VoteMap data site (built by tools/publish.py).
///
/// The site serves `manifest.json` listing each file with a SHA-256 hash; only files whose hash
/// changed are downloaded. Files are saved in Caches/remote and override the bundled copies.
/// With no site configured (VoteMapDataURL empty in Info.plist) everything stays bundled.
enum RemoteData {
    struct Manifest: Codable {
        struct File: Codable { let sha256: String; let bytes: Int; let kind: String?; let updated: String? }
        let version: Int
        let generated: String
        let files: [String: File]
    }

    /// e.g. https://<user>.github.io/<repo>/v1/  — set per build configuration via DATA_BASE_URL.
    static let baseURL: URL? = {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "VoteMapDataURL") as? String,
              !raw.isEmpty, let url = URL(string: raw.hasSuffix("/") ? raw : raw + "/") else { return nil }
        return url
    }()

    static var isConfigured: Bool { baseURL != nil }

    /// When the site was last rebuilt, from the most recent manifest fetched.
    nonisolated(unsafe) private(set) static var lastGenerated: Date?

    private static var dir: URL { URL.cachesDirectory.appending(path: "remote", directoryHint: .isDirectory) }
    private static var appliedManifestURL: URL { dir.appending(path: "manifest.json") }

    /// When the site built the downloaded copy of a file (the manifest it came with), so it can be compared
    /// with the copy bundled in the app by build time rather than by when it was downloaded.
    static func builtDate(_ name: String) -> Date? {
        guard let d = try? Data(contentsOf: appliedManifestURL),
              let m = try? JSONDecoder().decode(Manifest.self, from: d), m.files[name] != nil else { return nil }
        return ISO8601DateFormatter().date(from: m.generated)
    }

    /// Local copy of a file downloaded from the site, if any.
    static func cachedFile(_ name: String) -> URL? {
        let url = dir.appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Fetch the manifest and download any changed files among `names`.
    /// Returns the names that were updated. With `skippingFailures`, a file that can't be downloaded is left for
    /// next time and the others still count; otherwise the first failure stops the sync.
    @discardableResult
    static func sync(_ names: [String], skippingFailures: Bool = false) async throws -> [String] {
        guard let base = baseURL else { return [] }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let remote = try JSONDecoder().decode(Manifest.self, from: try await get(base.appending(path: "manifest.json")))
        lastGenerated = ISO8601DateFormatter().date(from: remote.generated)
        var applied = (try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: appliedManifestURL)))?.files ?? [:]

        var updated: [String] = []
        for name in names {
            guard let entry = remote.files[name] else { continue }
            if applied[name]?.sha256 == entry.sha256, cachedFile(name) != nil { continue }
            do {
                let data = try await get(base.appending(path: name))
                try data.write(to: dir.appending(path: name), options: .atomic)
            } catch {
                if skippingFailures { continue }
                throw error
            }
            applied[name] = entry
            updated.append(name)
        }
        if !updated.isEmpty {
            let m = Manifest(version: remote.version, generated: remote.generated, files: applied)
            try JSONEncoder().encode(m).write(to: appliedManifestURL, options: .atomic)
        }
        return updated
    }

    /// Every file the site lists now (fetches the manifest; downloads nothing).
    static func listedFiles() async throws -> [String] {
        guard let base = baseURL else { return [] }
        let remote = try JSONDecoder().decode(Manifest.self, from: try await get(base.appending(path: "manifest.json")))
        lastGenerated = ISO8601DateFormatter().date(from: remote.generated)
        return Array(remote.files.keys)
    }

    private static func get(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("VoteMap/0.1 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw LiveResultsError.unavailable
        }
        return data
    }
}
