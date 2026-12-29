import Foundation
import Testing
@testable import Blinker

private func client(_ name: String, action: String = "sign a commit", host: String? = nil) -> Request {
    Request(pid: 123, started: .now, exe: "/usr/bin/git", knownLocation: true,
            who: name, action: action, command: "hidden-argument", place: "~/work/project (secret-branch)",
            host: host, gitSigning: host == nil)
}

@Test func alertPrivacyLevels() {
    let request = client("Codex")
    let alert = Activity.request(request, action: request.title, via: .card)
    #expect(alert.displayed(.detailed) == alert)
    #expect(alert.popup.detail.contains("secret-branch"))
    for privacy in [AlertPrivacy.standard, .minimal] {
        let reduced = alert.displayed(privacy)
        for text in [reduced.popup.detail, reduced.notice.body] {
            #expect(text.contains("Codex"))
            #expect(text.contains("project") == (privacy == .standard))
            #expect(!text.contains("secret-branch") && !text.contains("hidden-argument"))
        }
        #expect(reduced.iconRole == .commit)
    }
}

@Test func overlappingPrivacy() throws {
    let push = client("Terminal", action: "push to team/demo on private.host", host: "private.host")
    let ssh = client("Claude Code", action: "connect to secret.host", host: "secret.host")
    let items = [push, ssh].map { Activity.request($0, action: $0.title, via: .ssh) }
    for level in [AlertPrivacy.standard, .minimal] {
        let filtered = items.map { $0.displayed(level) }
        let combined = try #require(Activity.combined(filtered, muted: []))
        for text in [combined.notice.body, combined.popup.detail] {
            #expect(!text.contains(".host"))
            #expect(text.contains("team/demo") == (level == .standard))
            #expect(text.contains("Terminal") && text.contains("Claude Code"))
        }
        #expect(Activity.combined(filtered, muted: [.git, .ssh]) == nil)
    }
}

@Test func warningReasonsSurvivePrivacy() {
    for (suffix, expected) in [("forwards your key", "forwarding"), ("via custom ssh options", "routing"), ("non-ASCII name", "Non-ASCII")] {
        let r = client("Terminal", action: "connect to hidden", host: "hidden (\(suffix))")
        let alert = Activity.request(r, action: r.title, via: .ssh)
        for level in AlertPrivacy.allCases {
            let value = alert.displayed(level)
            #expect(value.popup.caution?.contains(expected) == true)
            #expect(value.notice.body.hasPrefix("Warning:"))
            if level != .detailed { #expect(!value.notice.body.contains("hidden")) }
        }
    }
}

@Test func multipleSourcesAreBounded() {
    let first = client("Codex")
    let second = client("Claude\u{202e} Code", action: "push to secret on internal", host: "internal")
    var third = client("Terminal")
    third.launcher = "/tmp/private"
    let wait = Wait(began: .now, requests: [first, first, second, third], looked: true)
    let alert = Activity.card(wait, privacy: .minimal)
    #expect(wait.likely == nil && alert.warning)
    #expect(alert.notice.body.hasPrefix("Warning: Temporary launcher"))
    #expect(alert.popup.detail.contains("Codex · Sign a commit"))
    #expect(alert.popup.detail.contains("\nClaude Code · Push"))
    #expect(alert.popup.detail.split(separator: "\n").count == 3)
    #expect(alert.popup.detail.contains("+2 more connections"))
    #expect(!alert.notice.body.contains("secret") && !alert.notice.body.contains("/tmp"))
    #expect(!alert.popup.detail.contains("Terminal"))
    let full = Activity.card(wait)
    #expect(full.popup.detail.contains("Push to secret on internal"))
    #expect(full.popup.detail.contains("secret-branch"))
    let standard = Activity.card(wait, privacy: .standard)
    #expect(standard.popup.detail.contains("project"))
    #expect(!standard.popup.detail.contains("secret-branch"))
}

@Test func monitoringMessagesOmitRawErrors() {
    #expect(MonitoringNotice.message(card: nil, usb: false) == nil)
    #expect(MonitoringNotice.message(card: "Must be admin", usb: false)?.contains("permission") == true)
    #expect(MonitoringNotice.message(card: nil, usb: true)?.contains("USB") == true)
    let both = MonitoringNotice.message(card: "Couldn't start /private/path", usb: true) ?? ""
    #expect(both.contains("USB") && both.contains("Smart-card") && !both.contains("/private"))
}

@Test func rapidChangesPreserveCancellation() {
    var wait = Wait(began: .now, requests: [client("Tool")], looked: true)
    wait.stopped = [wait.requests[0].id]
    let cancelled = Activity.card(wait)
    let checking = Activity.checking(.fido)
    var failures = 0
    for i in 0..<10000 {
        let level = AlertPrivacy.allCases[i % 3]
        let items = [checking, cancelled].map { $0.displayed(level) }
        if Activity.combined(items, muted: Set(AlertKind.allCases)) != cancelled { failures += 1 }
    }
    #expect(failures == 0)
}
