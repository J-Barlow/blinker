import Foundation

enum AlertKind: String, CaseIterable {
    case git = "Git over SSH or smart card"
    case ssh = "SSH"
    case fido = "Browser and other FIDO2"
    case card = "Smart cards"
}

struct Activity: Equatable {
    var kind: AlertKind
    var title: String
    var detail: String
    var unidentifiedPurpose = false
    var warning = false
    var checking = false
    var cancelled = false
    var agent: String?

    var artwork: SourceArtwork?
    var operation: IconRole?
    var destination: String?
    var caution: String?

    var popup: Self {
        // Initial hardware messages already match the prepared layout.
        if checking { return self }
        var copy = self
        if let caution, copy.detail.hasPrefix(caution + "\n") {
            copy.detail.removeFirst(caution.count + 1)
        }
        if copy.detail.hasPrefix("Started by ") { copy.detail.removeFirst("Started by ".count) }
        copy.detail = copy.detail.replacingOccurrences(of: "\n", with: " · ")
        if let destination, title.hasSuffix(" on " + destination) {
            copy.title = String(title.dropLast(destination.count + 4))
            copy.detail += " · " + destination
        }
        return copy
    }

    static func checking(_ kind: AlertKind) -> Self {
        let title: String
        switch kind {
        case .ssh: title = "SSH is using your YubiKey"
        case .fido: title = "YubiKey tap requested"
        default: title = "YubiKey · Smart card"
        }
        return Self(kind: kind, title: title, detail: "Identifying app…", checking: true)
    }

    static func unknown(_ kind: AlertKind, _ detail: String) -> Self {
        Self(kind: kind, title: checking(kind).title, detail: detail, unidentifiedPurpose: true, warning: true)
    }

    static func request(_ r: Request, action: String, via channel: AlertKind) -> Self {
        let operation = IconRole.operation(r)
        let git = r.gitSigning || operation == .git || operation == .push || operation?.family == .fetch
        let kind: AlertKind = git ? .git : channel
        let source = r.who.map { Sanitize.clean(Sanitize.redactTokens($0), limit: 48) }
        let prefix = channel == .card ? "Possible source: " : "Started by "
        var lines = [source.map { prefix + $0 } ?? "Source unknown"]
        if r.gitSigning, let place = r.place {
            let parts = place.components(separatedBy: " (")
            let folder = parts[0].basename + place.dropFirst(parts[0].count)
            lines.append(Sanitize.clean(Sanitize.redactTokens(folder), limit: 140))
        }
        let caution = r.caution
        if let caution { lines.insert(caution, at: 0) }
        let title = action == "Sign a commit" ? "Sign a Git commit" : action == "Sign a tag" ? "Sign a Git tag" : action
        return Self(kind: kind, title: Sanitize.clean(Sanitize.redactTokens(title), limit: 320),
                    detail: lines.joined(separator: "\n"),
                    unidentifiedPurpose: r.action.hasPrefix("use your key ("),
                    warning: source == nil || caution != nil,
                    agent: r.agentName ?? source.flatMap { Requests.agentNames.values.contains($0) ? $0 : nil },
                    artwork: r.artwork,
                    operation: operation,
                    destination: git && caution == nil ? r.host.map { Sanitize.clean(Sanitize.redactTokens($0), limit: 100) } : nil,
                    caution: caution)
    }

    static func card(_ wait: Wait) -> Self {
        if !wait.stopped.isEmpty {
            return Self(kind: .card, title: "Cancellation requested", detail: "Don’t touch until the key stops blinking.",
                        warning: true, cancelled: true)
        }
        if wait.interrupted { return .unknown(.card, "Monitoring interrupted. Don’t touch the key.") }
        guard wait.looked else { return .checking(.card) }
        guard let r = wait.likely else {
            return .unknown(.card, wait.requests.isEmpty ? "Blinker can’t identify the requesting app." :
                "Several apps are connected.")
        }
        return .request(r, action: r.title, via: .card)
    }

    // Reuse only the sanitized display fields. Keep cautions above the action
    // when macOS truncates a long notification.
    var notice: (title: String, body: String) {
        if cancelled { return (title, detail) }
        if warning { return ("Check YubiKey activity", detail + "\n" + title) }
        return (title, detail)
    }

    static func combined(_ items: [Self], muted: Set<AlertKind>) -> Self? {
        if let cancelled = items.first(where: { $0.cancelled }) { return cancelled }
        let allowed = items.filter {
            if muted.contains($0.kind) { return false }
            // Until classified, Git signing can look like SSH or smart-card activity.
            return !$0.checking || !muted.contains(.git) || ![.ssh, .card].contains($0.kind)
        }
        guard let first = allowed.first else { return nil }
        guard items.count > 1 else { return first }
        // Put specific cautions ahead of long titles and general uncertainty.
        let ordered = allowed.sorted { lhs, rhs in
            if (lhs.caution != nil) != (rhs.caution != nil) { return lhs.caution != nil }
            return lhs.warning && !rhs.warning
        }
        let details = ordered.map {
            $0.caution == nil ? $0.title + "\n" + $0.detail : $0.detail + "\n" + $0.title
        }.joined(separator: "\n\n")
        return Self(kind: first.kind, title: "YubiKey activity", detail: details, unidentifiedPurpose: true, warning: true,
                    caution: allowed.compactMap(\.caution).first)
    }
}

// An open helper can be a brief probe. Only announce it after two matching
// observations. Confirmed FIDO touch events never go through this filter.
struct StableObservation<Value: Equatable> {
    private var previous: Value?
    private(set) var active: Value?
    mutating func observe(_ value: Value?) -> Bool {
        defer { previous = value }
        guard value != active else { return false }
        let old = active
        active = previous == value ? value : nil
        return old != active
    }
}
