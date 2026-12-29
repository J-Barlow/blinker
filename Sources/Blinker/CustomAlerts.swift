import Foundation

// Only save the visible app label and action the user chose. No command, path,
// host or history entry is needed to recognize the next occurrence.
struct AlertMatch: Hashable, Codable {
    let app: String
    let role: IconRole
}

struct CustomAlert: Equatable, Codable {
    let match: AlertMatch
    let id: UUID
    let name: String
}

extension Activity {
    var alertMatch: AlertMatch? {
        guard !checking, !cancelled, !warning, !multipleSources, !unidentifiedPurpose,
              caution == nil, let matchApp, !matchApp.isEmpty else { return nil }
        return AlertMatch(app: matchApp, role: iconRole)
    }
}

@MainActor
final class CustomAlerts {
    private let defaults: UserDefaults
    private let key = "customAlerts.v1"
    private(set) var rules: [AlertMatch: CustomAlert] = [:]

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([CustomAlert].self, from: data) {
            for rule in saved { rules[rule.match] = rule }
        }
    }

    func save(_ match: AlertMatch, name: String) {
        let title = Sanitize.clean(name, limit: 40)
        guard !title.isEmpty else { return }
        rules[match] = CustomAlert(match: match, id: rules[match]?.id ?? UUID(), name: title)
        persist()
    }

    func remove(_ match: AlertMatch) {
        guard let rule = rules.removeValue(forKey: match) else { return }
        PopupColors(defaults).scoped(rule.id).reset(match.role)
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(Array(rules.values)), forKey: key)
    }

    func applying(to activity: Activity) -> Activity {
        guard !rules.isEmpty, let match = activity.alertMatch, let rule = rules[match] else { return activity }
        var copy = activity
        copy.customID = rule.id
        // Keep the actual action visible, even when the user picks a nickname.
        copy.title = rule.name + " · " + activity.title
        return copy
    }
}
