import AppKit

// Artwork is selected from local applications, never from a remote command,
// a repository name, or a hostname. Prefer the outermost identifiable application over an embedded CLI.
enum SourceArtwork: Hashable {
    case application(String)
    case codex
    case claude

    static func applicationPath(_ path: String) -> Self? {
        guard Requests.appName(path) != nil, let end = path.range(of: ".app/Contents/"),
              !path.split(separator: "/").contains("..") else { return nil }
        return .application(String(path[..<end.lowerBound]) + ".app")
    }

    static func origin(_ chain: [Proc]) -> Self? {
        for p in chain.reversed() where p.exe != Requests.onePasswordSigner {
            if let source = applicationPath(p.exe) { return source }
        }
        if let agent = Requests.agent(chain) {
            switch agent {
            case "Codex": return .codex
            case "Claude Code": return .claude
            default: return nil
            }
        }
        return nil
    }

    private var path: String {
        switch self {
        case .application(let path): path
        case .claude: "/Applications/Claude.app"
        case .codex: "/Applications/ChatGPT.app/Contents/Resources/icon-codex-dark-color.png"
        }
    }

    private static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 32
        return cache
    }()

    var cached: NSImage? { Self.images.object(forKey: path as NSString) }

    // Called off the UI thread so a cold lookup never holds up a touch prompt.
    func load() -> NSImage? {
        if let cached { return cached }
        let url = URL(fileURLWithPath: path)
        guard (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true else { return nil }
        let image: NSImage?
        if self == .codex {
            image = NSImage(contentsOf: url)
        } else {
            image = NSWorkspace.shared.icon(forFile: path)
        }
        guard let image else { return nil }
        Self.images.setObject(image, forKey: path as NSString)
        return image
    }
}
