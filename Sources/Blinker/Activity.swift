import Foundation

enum AlertKind: String, CaseIterable {
    case git = "Git over SSH or smart card"
    case ssh = "SSH"
    case fido = "Browser and other FIDO2"
    case card = "Smart cards"
}

enum AlertPrivacy: String, CaseIterable {
    case minimal = "Minimal"
    case standard = "Standard"
    case detailed = "Detailed"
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

    // Use structured fields for reduced detail. Never try to redact a finished headline.
    var sourceLine: String?
    var project: String?
    var multipleSources = false
    var matchApp: String?
    var customID: UUID?

    func displayed(_ privacy: AlertPrivacy) -> Self {
        guard privacy != .detailed, let sourceLine else { return self }
        var copy = self
        copy.title = iconRole.rawValue
        copy.destination = nil
        var repository: String?
        if privacy == .standard {
            if let project {
                repository = project
            } else if let destination, title.hasSuffix(" on " + destination),
                      let repo = title.dropLast(destination.count + 4).split(separator: " ").last,
                      !repo.isEmpty {
                repository = String(repo)
            }
        }
        copy.detail = [caution, sourceLine, repository]
            .compactMap { $0 }.joined(separator: "\n")
        return copy
    }

    var popup: Self {
        // Initial hardware messages already match the prepared layout.
        if checking { return self }
        var copy = self
        if let caution, copy.detail.hasPrefix(caution + "\n") {
            copy.detail.removeFirst(caution.count + 1)
        }
        if copy.detail.hasPrefix("Started by ") { copy.detail.removeFirst("Started by ".count) }
        if multipleSources { return copy }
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
        let sourceLine = source.map { prefix + $0 } ?? "Source unknown"
        var lines = [sourceLine]
        var project: String?
        if r.gitSigning, let place = r.place {
            let parts = place.components(separatedBy: " (")
            let name = parts[0].basename
            let folder = name + place.dropFirst(parts[0].count)
            let safe = Sanitize.clean(Sanitize.redactTokens(folder), limit: 140)
            project = safe.components(separatedBy: " (").first
            lines.append(safe)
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
                    operation: operation ?? (r.kind == .connect ? .ssh : nil),
                    destination: git && caution == nil ? r.host.map { Sanitize.clean(Sanitize.redactTokens($0), limit: 100) } : nil,
                    caution: caution, sourceLine: sourceLine, project: project, matchApp: source)
    }

    static func card(_ wait: Wait, privacy: AlertPrivacy = .detailed) -> Self {
        if !wait.stopped.isEmpty {
            return Self(kind: .card, title: "Cancellation requested", detail: "Don’t touch until the key stops blinking.",
                        warning: true, cancelled: true)
        }
        if wait.interrupted { return .unknown(.card, "Monitoring interrupted. Don’t touch the key.") }
        guard wait.looked else { return .checking(.card) }
        guard let r = wait.likely else {
            guard !wait.requests.isEmpty else {
                return .unknown(.card, "Blinker can’t identify the requesting app.")
            }
            // Bound the banner even if many clients share the agent. No single
            // client gets a Stop action or a privileged position as the requester.
            var names = [String]()
            var caution: String?
            for client in wait.requests {
                if caution == nil { caution = client.caution }
                guard names.count < 2 else { continue }
                let candidate = request(client, action: client.title, via: .card).displayed(privacy)
                let line = candidate.detail.split(separator: "\n").filter { !$0.hasPrefix("Warning:") }
                let source = line.first.map(String.init) ?? "Source unknown"
                let name = source.hasPrefix("Possible source: ") ? String(source.dropFirst("Possible source: ".count)) : source
                let context = line.dropFirst().joined(separator: " · ")
                let label = name + " · " + candidate.title + (context.isEmpty ? "" : " · " + context)
                if !names.contains(label) { names.append(label) }
            }
            let extra = wait.requests.count - names.count
            if extra > 0 { names.append("+\(extra) more connection\(extra == 1 ? "" : "s")") }
            let warning = caution ?? "Warning: Multiple possible sources"
            return Self(kind: .card, title: "\(wait.requests.count) connected clients",
                        detail: ([warning] + names).joined(separator: "\n"),
                        unidentifiedPurpose: true, warning: true, caution: warning, multipleSources: true)
        }
        return request(r, action: r.title, via: .card).displayed(privacy)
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

// Driver errors can contain paths and arbitrary stderr. Only post fixed explanations.
enum MonitoringNotice {
    static func message(card: String?, usb: Bool) -> String? {
        var lines = [String]()
        if let card {
            if card.contains("admin") { lines.append("Smart cards need permission to read the macOS system log.") }
            else if card.hasPrefix("Couldn't start") { lines.append("Smart-card log reader couldn’t start. Retrying automatically.") }
            else { lines.append("Smart-card log stream stopped. Retrying automatically.") }
        }
        if usb { lines.append("USB monitoring for FIDO2 and SSH security keys is unavailable. Retrying automatically.") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
