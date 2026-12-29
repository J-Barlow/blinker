import AppKit

enum IconRole: String, CaseIterable, Codable {
    case commit = "Sign a commit"
    case tag = "Sign a tag"
    case sshSign = "Sign with SSH"
    case gpgSign = "Sign with GPG"
    case signing = "Other signing"
    case push = "Push"
    case fetch = "Fetch"
    case pull = "Pull"
    case clone = "Clone"
    case download = "Download"
    case git = "Git"
    case ssh = "SSH"
    case tunnel = "SSH tunnel"
    case fido = "Browser / FIDO2"
    case card = "Smart card"
    case decrypt = "Decryption"
    case unknown = "Unknown purpose"
    case cancelled = "Cancellation"

    // New categories start with the same artwork and palette as their family.
    var family: Self {
        switch self {
        case .commit, .tag, .sshSign, .gpgSign: .signing
        case .pull, .clone, .download: .fetch
        case .tunnel: .ssh
        default: self
        }
    }

    var symbol: String {
        switch self {
        case .git: "arrow.triangle.branch"
        case .signing, .commit, .tag, .sshSign, .gpgSign: "pencil"
        case .push: "arrow.up"
        case .fetch, .pull, .clone, .download: "arrow.down"
        case .ssh, .tunnel: "terminal.fill"
        case .card: "creditcard"
        case .fido: "key.fill"
        case .decrypt: "lock.open.fill"
        case .unknown: "questionmark"
        case .cancelled: "stop.circle"
        }
    }

    var defaultRGB: Int {
        switch self {
        case .signing, .commit, .tag, .sshSign, .gpgSign: 0xA480FF
        case .push, .fetch, .pull, .clone, .download: 0xAFE3FF
        case .ssh, .tunnel: 0x36C3AE
        case .git, .card, .fido, .decrypt: 0xF1F3F5
        case .unknown: 0x343B45
        case .cancelled: 0xCBD0D7
        }
    }

    // Use the operation inferred from the local tool, independent of its host or app.
    static func operation(_ request: Request) -> Self? {
        switch request.action {
        case "sign a commit": return .commit
        case "sign a tag": return .tag
        case "sign with your SSH key": return .sshSign
        case "sign with your GPG key": return .gpgSign
        case "talk to a git remote": return .git
        default: break
        }
        switch request.kind {
        case .sign: return .signing
        case .decrypt: return .decrypt
        case .push: return .push
        case .fetch:
            switch request.action.split(separator: " ").first {
            case "download": return .download
            case "clone": return .clone
            case "pull": return .pull
            default: return .fetch
            }
        case .connect, .unknown: return nil
        }
    }

    // Cache by family so the first alert only pays for the symbols it uses.
    @MainActor private static var images: [Self: NSImage] = [:]

    @MainActor var image: NSImage? {
        if let cached = Self.images[family] { return cached }
        let image = Self.makeImage(family)
        Self.images[family] = image
        return image
    }

    @MainActor private static func makeImage(_ role: Self) -> NSImage? {
        let icon = NSImage(systemSymbolName: role.symbol, accessibilityDescription: role.rawValue)?
            .withSymbolConfiguration(.init(pointSize: 21, weight: .bold))
        guard [.signing, .push, .fetch].contains(role) else {
            return icon
        }
        let image = NSImage(size: NSSize(width: 44, height: 44), flipped: false) { _ in
            NSColor.black.setStroke()
            let line = NSBezierPath()
            line.lineCapStyle = .round
            if role == .signing {
                if let icon {
                    let size = icon.size
                    icon.draw(at: NSPoint(x: 22 - size.width / 2, y: 23 - size.height / 2),
                              from: .zero, operation: .sourceOver, fraction: 1)
                }
                line.lineWidth = 2.5
                line.move(to: NSPoint(x: 12, y: 8))
                line.line(to: NSPoint(x: 31, y: 8))
            } else {
                let tip: CGFloat = role == .push ? 36 : 17
                let wing: CGFloat = role == .push ? 28 : 25
                let arrow = NSBezierPath()
                arrow.lineWidth = 4
                arrow.lineCapStyle = .round
                arrow.lineJoinStyle = .round
                arrow.move(to: NSPoint(x: 22, y: 17))
                arrow.line(to: NSPoint(x: 22, y: 36))
                arrow.move(to: NSPoint(x: 14, y: wing))
                arrow.line(to: NSPoint(x: 22, y: tip))
                arrow.line(to: NSPoint(x: 30, y: wing))
                arrow.stroke()
                line.lineWidth = 3
                line.move(to: NSPoint(x: 11, y: 9.5))
                line.line(to: NSPoint(x: 33, y: 9.5))
            }
            line.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = role.rawValue
        return image
    }
}

extension Activity {
    var iconRole: IconRole {
        if cancelled { return .cancelled }
        if unidentifiedPurpose { return .unknown }
        if let operation { return operation }
        switch kind {
        case .git: return .git
        case .ssh: return .ssh
        case .card: return .card
        case .fido: return .fido
        }
    }
}

struct PopupColors {
    private let defaults: UserDefaults
    private var scope: String?

    func scoped(_ id: UUID) -> Self {
        var copy = self
        copy.scope = id.uuidString
        return copy
    }

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Copy legacy choices once so editing one action never changes its siblings.
        if !defaults.bool(forKey: "popup.perAction") {
            for role in IconRole.allCases {
                let legacy = role.family == .fetch ? "Fetch and download" :
                    role.family == .signing ? "Signing" : role.family.rawValue
                if defaults.object(forKey: key(role)) == nil,
                   let old = defaults.object(forKey: "popup.icon." + legacy) as? Int {
                    defaults.set(old, forKey: key(role))
                }
            }
            defaults.set(true, forKey: "popup.perAction")
        }
    }

    private func key(_ role: IconRole) -> String { "popup.icon." + (scope ?? role.rawValue) }
    private func inkKey(_ role: IconRole) -> String { "popup.ink." + (scope ?? role.rawValue) }
    private func symbolKey(_ role: IconRole) -> String { "popup.symbol." + (scope ?? role.rawValue) }

    private func decode(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255,
                green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    func color(_ role: IconRole) -> NSColor {
        decode(defaults.object(forKey: key(role)) as? Int ?? role.defaultRGB)
    }

    func ink(_ role: IconRole) -> NSColor? {
        (defaults.object(forKey: inkKey(role)) as? Int).map(decode)
    }

    static func automaticInk(_ fill: NSColor) -> NSColor {
        let rgb = fill.usingColorSpace(.sRGB) ?? .black
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
        return luminance > 0.179 ? .black : .white
    }

    private func save(_ color: NSColor, key: String) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return }
        func byte(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        let value = byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent)
        defaults.set(value, forKey: key)
    }

    func set(_ color: NSColor, for role: IconRole) { save(color, key: key(role)) }

    func setInk(_ color: NSColor?, for role: IconRole) {
        if let color { save(color, key: inkKey(role)) }
        else { defaults.removeObject(forKey: inkKey(role)) }
    }

    func symbol(_ role: IconRole) -> String? { defaults.string(forKey: symbolKey(role)) }

    func setSymbol(_ name: String?, for role: IconRole) {
        if let name, !Self.symbols.contains(where: { $0.name == name }) { return }
        defaults.set(name, forKey: symbolKey(role))
    }

    static let symbols: [(name: String, label: String)] = [
        ("pencil", "Pencil"), ("signature", "Signature"), ("pencil.line", "Write"),
        ("doc.text", "Document"), ("tag.fill", "Tag"), ("arrow.triangle.branch", "Branch"),
        ("arrow.up", "Up"), ("arrow.down", "Down"), ("tray.and.arrow.up", "Upload"),
        ("tray.and.arrow.down", "Download"), ("arrow.left.arrow.right", "Transfer"), ("doc.on.doc", "Copy"),
        ("terminal.fill", "Terminal"), ("network", "Network"), ("server.rack", "Server"),
        ("globe", "Globe"), ("link", "Link"), ("externaldrive.fill", "Drive"),
        ("key.fill", "Key"), ("lock.fill", "Lock"), ("lock.open.fill", "Unlock"),
        ("creditcard", "Card"), ("questionmark", "Question mark"), ("stop.circle", "Stop")
    ]

    @MainActor func image(_ role: IconRole) -> NSImage? {
        guard let name = symbol(role),
              let icon = NSImage(systemSymbolName: name, accessibilityDescription: role.rawValue) else { return role.image }
        return icon.withSymbolConfiguration(.init(pointSize: 21, weight: .bold))
    }

    func reset(_ role: IconRole) {
        defaults.removeObject(forKey: key(role))
        defaults.removeObject(forKey: inkKey(role))
        defaults.removeObject(forKey: symbolKey(role))
    }

    func reset() {
        for role in IconRole.allCases {
            defaults.removeObject(forKey: key(role))
            defaults.removeObject(forKey: inkKey(role))
        }
    }

    func resetIcons() {
        for role in IconRole.allCases { defaults.removeObject(forKey: symbolKey(role)) }
    }
}
