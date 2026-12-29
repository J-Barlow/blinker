import AppKit
import Testing
@testable import Blinker

@MainActor
private func fixture(_ body: (CustomAlerts, UserDefaults) throws -> Void) rethrows {
    let suite = "BlinkerTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(CustomAlerts(defaults), defaults)
}

private func sample() -> Activity {
    let request = Request(pid: 123, started: .now, exe: "/usr/bin/git", knownLocation: true,
                          who: "Example", action: "sign a commit", command: "private-command",
                          place: "demo (private-branch)", gitSigning: true)
    return Activity.request(request, action: request.title, via: .card)
}

@MainActor @Test func customAlertLifecycle() throws {
    try fixture { rules, defaults in
        let activity = sample()
        let match = try #require(activity.alertMatch)
        rules.save(match, name: "  ")
        #expect(rules.rules.isEmpty)
        rules.save(match, name: "My\u{202e} commits")
        let id = try #require(rules.rules[match]?.id)
        let palette = PopupColors(defaults)
        let custom = palette.scoped(id)
        custom.setSymbol("star", for: .commit)
        #expect(custom.symbol(.commit) == nil)
        custom.setSymbol("tag.fill", for: .commit)
        custom.set(.red, for: .commit)
        custom.setInk(.green, for: .commit)
        #expect(palette.symbol(.commit) == nil && palette.ink(.commit) == nil)
        let restored = CustomAlerts(defaults)
        #expect(restored.applying(to: activity).title == "My commits · Sign a Git commit")
        restored.save(match, name: "Renamed")
        #expect(restored.rules[match]?.id == id)
        #expect(custom.symbol(.commit) == "tag.fill")
        let data = try #require(defaults.data(forKey: "customAlerts.v1"))
        #expect(!String(decoding: data, as: UTF8.self).contains("private"))
        restored.remove(match)
        #expect(CustomAlerts(defaults).rules.isEmpty)
        #expect(custom.symbol(.commit) == nil && custom.ink(.commit) == nil)
        #expect(custom.color(.commit) == palette.color(.commit))
    }
}

@MainActor @Test func customAlertsRespectPrivacyAndWarnings() throws {
    try fixture { rules, _ in
        let activity = sample()
        rules.save(try #require(activity.alertMatch), name: "Personal")
        for level in AlertPrivacy.allCases {
            let original = activity.displayed(level)
            let result = rules.applying(to: original)
            #expect(result.title.hasPrefix("Personal · "))
            #expect(result.detail == original.detail && result.iconRole == original.iconRole)
            #expect(result.notice.body.contains("private-branch") == (level == .detailed))
        }
        for flag in [\Activity.warning, \.checking, \.multipleSources, \.cancelled, \.unidentifiedPurpose] {
            var blocked = activity
            blocked[keyPath: flag] = true
            #expect(blocked.alertMatch == nil && rules.applying(to: blocked) == blocked)
        }
        var other = activity
        other.matchApp = "Another app"
        #expect(rules.applying(to: other) == other)
        other.matchApp = activity.matchApp
        other.operation = .tag
        #expect(rules.applying(to: other) == other)
        let browser = Activity(kind: .fido, title: "Tap", detail: "Browser has the key open", matchApp: "Browser")
        rules.save(try #require(browser.alertMatch), name: "Web")
        #expect(rules.applying(to: browser).title == "Web · Tap")
        #expect(Activity.checking(.fido).alertMatch == nil)
    }
}

@MainActor @Test func customAlertBurst() throws {
    try fixture { _, defaults in
        let activity = sample()
        let entries = (0..<1000).map { CustomAlert(match: AlertMatch(app: "Tool \($0)", role: .commit), id: UUID(), name: "Label \($0)") }
        defaults.set(try JSONEncoder().encode(entries), forKey: "customAlerts.v1")
        let rules = CustomAlerts(defaults)
        var hit = activity
        hit.matchApp = "Tool 999"
        let checking = Activity.checking(.fido)
        var failures = 0
        for i in 0..<30000 {
            let item = i % 3 == 0 ? hit : (i % 3 == 1 ? checking : activity)
            if (rules.applying(to: item).customID != nil) != (i % 3 == 0) { failures += 1 }
        }
        #expect(failures == 0)
    }
}
