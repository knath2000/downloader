import AppKit

struct ClipboardManager {
    static var currentURL: String? {
        NSPasteboard.general.string(forType: .string) ?? NSPasteboard.general.string(forType: .URL)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Copies every unique non-empty URL on its own line. Returns the number copied.
    @discardableResult
    static func copyAll(_ urls: [String]) -> Int {
        var seen = Set<String>()
        let unique = urls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !unique.isEmpty else { return 0 }
        copy(unique.joined(separator: "\n"))
        return unique.count
    }

    /// Returns true if the URL looks like a video page (has a host and path).
    static func isLikelyVideoURL(_ url: String) -> Bool {
        guard let parsed = URL(string: url),
              let host = parsed.host(),
              !host.isEmpty,
              !parsed.pathExtension.isEmpty || parsed.path != "/" else { return false }

        // Filter out obviously non-video domains
        let nonVideoExtensions = ["htm", "html", "php", "asp", "aspx", "jsp", "cgi"]
        if !parsed.pathExtension.isEmpty && nonVideoExtensions.contains(parsed.pathExtension.lowercased()) {
            return false
        }

        return true
    }

    @available(*, deprecated, message: "Use isLikelyVideoURL instead")
    static func isNativeVideoPageURL(_ url: String) -> Bool {
        if let parsed = URL(string: url) {
            return parsed.host()?.contains("pmvhaven.com") == true
        }
        return false
    }
}
