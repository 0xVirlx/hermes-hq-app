import Foundation

/// The line at the very bottom of the watch's Settings that says which build is on the wrist, e.g. "Version 1.0.8 (202612141454)".
nonisolated enum WatchBuildInfo {
    /// `short` is `CFBundleShortVersionString`, `build` is `CFBundleVersion`; blank or missing parts are left out.
    /// Nil (no line) when the bundle names neither.
    static func line(short: String?, build: String?) -> String? {
        let short = short?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let build = build?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        switch (short, build) {
        case let (short?, build?): return "Version \(short) (\(build))"
        case let (short?, nil): return "Version \(short)"
        case let (nil, build?): return "Build \(build)"
        case (nil, nil): return nil
        }
    }

    /// This app's own line.
    static func line(bundle: Bundle = .main) -> String? {
        line(short: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
             build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
    }
}

private extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
