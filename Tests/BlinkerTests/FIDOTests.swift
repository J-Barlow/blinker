import Foundation
import Testing
@testable import Blinker

@Test func fidoReports() {
    func parse(_ tail: [UInt8]) -> FIDOEvent? {
        ([0, 1, 2, 3] + tail).withUnsafeBufferPointer { FIDOEvent($0) }
    }
    let touch = parse([0xbb, 0, 1, 2])
    #expect(touch?.waiting == true)
    #expect(touch?.channel == 0x010203)
    #expect(parse([0xbb, 0, 1, 1])?.waiting == false)
    #expect(parse([0x90, 0, 1, 0])?.waiting == false)
    #expect(parse([0xbb, 0, 1]) == nil)
    #expect(parse([0xbb, 0, 2, 2]) == nil)
    #expect(parse([0xbb, 0, 1, 3]) == nil)
    #expect(parse([0x3b, 0, 1, 2]) == nil)
}

@Test func requestDetails() {
    func reason(_ args: [String]) -> String {
        var client = Proc(pid: 10, ppid: 1, started: .now, name: args[0])
        client.exe = "/usr/bin/" + args[0]
        client.argv = args
        let request = Request(pid: 10, started: .now, exe: client.exe, knownLocation: true,
                              who: "Terminal", action: Tool(client).action ?? "use the key",
                              command: "", place: nil, host: args[0] == "ssh" ? SSH.parse(args)?.displayHost : nil)
        let info = TouchReason.describe(request, client: client)
        return info.title + "\n" + info.detail
    }
    let tunnel = reason(["ssh", "-N", "-o", "IdentitiesOnly=yes", "-i", "private-path",
                         "-L", "8080:localhost:8080", "demo@example.org"])
    #expect(tunnel == "Open an SSH tunnel to example.org\nStarted by Terminal")
    let sign = ["ssh-keygen", "-Y", "sign", "-f", "private-path", "-n", "example-signing", "private-file"]
    #expect(reason(sign) == "Sign with your SSH key\nStarted by Terminal")
    #expect(reason(["ssh-keygen", "-Y", "sign", "-n", "other", "-f", "private-path"]) == "Sign with your SSH key\nStarted by Terminal")
    #expect(reason(["ssh", "git@example.org", "git-receive-pack 'demo/app.git'"]) == "Push to demo/app on example.org\nStarted by Terminal")
    #expect(!reason(["ssh", "user@example.org", "secret-command"]).contains("secret-command"))
    #expect(TouchReason.fido([10, 11]).detail.contains("Several"))
    #expect(TouchReason.fido([]).detail.contains("unknown"))
}

@Test func smartCardDetails() {
    var wait = Wait(began: .now, looked: true)
    let request = Request(pid: 12, started: .now, exe: "/usr/bin/git", knownLocation: true,
                          who: "Terminal", action: "sign a commit", command: "", place: nil)
    wait.requests = [request]
    #expect(Activity.card(wait).title == "Sign a Git commit")
    wait.requests.append(request)
    #expect(Activity.card(wait).warning)
    wait.stopped.insert(request.id)
    #expect(Activity.card(wait).cancelled)
}

@Test func signingContext() {
    var signer = Proc(pid: 91, ppid: 90, started: .now, name: "op-ssh-sign")
    signer.exe = Requests.onePasswordSigner
    signer.argv = ["op-ssh-sign", "-Y", "sign", "-n", "git", "-f", "private"]
    #expect(Tool(signer).isHelper(for: "commit"))
    #expect(Tool.isKnownLocation(signer.exe))
    signer.exe = "/tmp/op-ssh-sign"
    #expect(!Tool(signer).isHelper(for: "commit"))
    var cli = Proc(pid: 89, ppid: 88, started: .now, name: "node")
    cli.exe = "/usr/bin/node"
    cli.argv = ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"]
    #expect(Requests.agent([cli]) == "Claude Code")
    cli.argv = ["node", "/opt/homebrew/lib/node_modules/@openai/codex/bin/codex.js"]
    #expect(Requests.agent([cli]) == "Codex")
    #expect(SourceArtwork.origin([cli]) == .codex)
    cli.exe = "/Applications/Claude.app/Contents/MacOS/Claude"
    #expect(Requests.origin([cli]) == "Claude")
    #expect(SourceArtwork.origin([cli]) == .application("/Applications/Claude.app"))
    let request = Request(pid: 91, started: .now, exe: Requests.onePasswordSigner,
                          knownLocation: true, who: "Codex", action: "sign a commit",
                          command: "hidden", place: "~/private/demo (fix/login)", gitSigning: true)
    #expect(Activity.request(request, action: request.title, via: .ssh).detail ==
            "Started by Codex\ndemo (fix/login)")
}

@Test func alertPriorities() {
    let ssh = Activity(kind: .ssh, title: "Connect to example.org", detail: "Codex")
    let fido = Activity.checking(.fido)
    let both = Activity.combined([ssh, fido], muted: [])
    #expect(both?.warning == true)
    #expect(both?.detail.contains("example.org") == true)
    #expect(both?.detail.contains("Codex") == true)
    #expect(Activity.combined([ssh, fido], muted: [.ssh])?.detail.contains("example.org") == false)
    #expect(Activity.combined([ssh, fido], muted: [.ssh, .fido]) == nil)
    var wait = Wait(began: .now)
    wait.stopped.insert(UUID())
    let stop = Activity.combined([ssh, Activity.card(wait), fido], muted: [.card])
    #expect(stop?.cancelled == true)
    #expect(stop?.title == "Cancellation requested")
}

@Test func channelsAndAttribution() {
    let r = Request(pid: 1, started: .now, exe: "/usr/bin/ssh-keygen", knownLocation: true,
                    who: "Codex", action: "sign a commit", command: "secret", place: "~/private/demo", gitSigning: true)
    let git = Activity.request(r, action: r.title, via: .ssh)
    #expect(git.agent == "Codex")
    #expect(!git.detail.contains("private"))
    #expect(git.kind == .git)
    #expect(Activity.combined([git], muted: [.git]) == nil)
    #expect(Activity.combined([.checking(.ssh)], muted: [.git]) == nil)
    #expect(Activity.combined([git], muted: [.ssh]) == git)
}

@Test func shortProbesStayQuiet() {
    var filter = StableObservation<Int>()
    func observe(_ value: Int?) -> Bool { filter.observe(value) }
    #expect(!observe(1))
    #expect(!observe(nil))
    #expect(!observe(2))
    #expect(!observe(3))
    #expect(observe(3))
    #expect(filter.active == 3)
    #expect(!observe(3))
    #expect(observe(nil))
    #expect(filter.active == nil)
    #expect(!observe(3))
}

@Test func lightweightPopup() {
    let r = Request(pid: 1, started: .now, exe: "/usr/bin/git", knownLocation: true, who: "Codex", action: "sign a commit", command: "", place: "~/private/demo", gitSigning: true)
    let popup = Activity.request(r, action: r.title, via: .ssh).popup
    #expect(popup.detail == "Codex · demo")
    #expect(popup.title == "Sign a Git commit")
    #expect(popup.iconRole == .commit)
    let tag = Request(pid: 2, started: .now, exe: "/usr/bin/git", knownLocation: true, who: "Codex", action: "sign a tag", command: "", place: nil, gitSigning: true)
    #expect(Activity.request(tag, action: tag.title, via: .card).popup.iconRole == .tag)
    #expect(Activity.checking(.fido).popup.title == "YubiKey tap requested")
    let unknown = Activity.unknown(.card, "Unknown")
    #expect(unknown.popup == unknown)
}

@Test func hardwareChannelsOnly() {
    #expect(Set(AlertKind.allCases) == [.ssh, .fido, .card, .git])
}

@Test func iconPriority() {
    var alert = Activity(kind: .git, title: "Sign", detail: "")
    #expect(alert.iconRole == .git)
    alert.agent = "Codex"
    #expect(alert.popup.iconRole == .git)
    alert.operation = .push
    #expect(alert.iconRole == .push)
    alert.unidentifiedPurpose = true
    #expect(alert.iconRole == .unknown)
    alert.cancelled = true
    #expect(alert.iconRole == .cancelled)
    #expect(IconRole.push.defaultRGB == IconRole.fetch.defaultRGB)
    #expect(IconRole.signing.defaultRGB == 0xA480FF)
    #expect(IconRole.ssh.defaultRGB == 0x36C3AE)
}

@Test func independentPopupColors() {
    let name = "BlinkerTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let palette = PopupColors(defaults)
    let original = palette.color(.git)
    let warning = palette.color(.unknown)
    palette.set(.white, for: .git)
    #expect(PopupColors(defaults).color(.git).redComponent == 1)
    #expect(palette.color(.unknown) == warning)
    palette.reset()
    #expect(palette.color(.git) == original)
}

@Test func localSourceIcons() {
    #expect(TouchReason.fido([]).iconRole == .fido)
    #expect(TouchReason.fido([]).artwork == nil)
    #expect(SourceArtwork.applicationPath("/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal") == .application("/System/Applications/Utilities/Terminal.app"))
    #expect(SourceArtwork.applicationPath("/Applications/T3 Code.app/Contents/MacOS/T3") == .application("/Applications/T3 Code.app"))
    #expect(SourceArtwork.applicationPath("/Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper") == .application("/Applications/Google Chrome.app"))
    #expect(SourceArtwork.applicationPath("/tmp/Fake.app/Contents/MacOS/Fake") == nil)
    var r = Request(pid: 1, started: .now, exe: "/usr/bin/ssh", knownLocation: true, who: nil, action: "push to repo", command: "", place: nil)
    r.host = "github.com"
    let known = Activity.request(r, action: r.title, via: .ssh)
    #expect(known.iconRole == .push && known.artwork == nil)
    r.host = "github.com.example.org"
    #expect(Activity.request(r, action: r.title, via: .ssh).iconRole == .push)
    let other = Request(pid: 1, started: .now, exe: "/usr/bin/ssh", knownLocation: true, who: "Codex", action: "use your key (unknown)", command: "", place: nil, artwork: .codex)
    let unknown = Activity.request(other, action: other.title, via: .ssh)
    #expect(unknown.iconRole == .unknown && unknown.artwork == .codex)
}

@Test func operationBeforeHostOrApp() {
    func popup(_ action: String, host: String? = nil) -> Activity {
        let r = Request(pid: 1, started: .now, exe: "/usr/bin/ssh", knownLocation: true,
                        who: "Terminal", action: action, command: "", place: nil, host: host)
        return Activity.request(r, action: r.title, via: .ssh).popup
    }
    let push = popup("push to demo/app on github.com", host: "github.com")
    #expect(push.title == "Push to demo/app")
    #expect(push.detail == "Terminal · github.com")
    #expect(push.iconRole == .push)
    #expect(popup("fetch from demo/app on github.com", host: "github.com").iconRole == .fetch)
    #expect(popup("download from example.org").iconRole == .download)
    let fetch = "fetch from demo/app on github.com"
    #expect(popup(Git.transfer(fetch, command: "clone")).iconRole == .clone)
    #expect(popup(Git.transfer(fetch, command: "pull")).iconRole == .pull)
    #expect(Git.transfer("push to demo on github.com", command: "pull") == "push to demo on github.com")
    #expect(popup("talk to a git remote").iconRole == .git)
    #expect(popup("connect to github.com", host: "github.com").iconRole == .ssh)
    #expect(popup("sign with your SSH key").iconRole == .sshSign)
    #expect(popup("sign with your GPG key").iconRole == .gpgSign)
    #expect(popup("decrypt with your GPG key").iconRole == .decrypt)
    let host = "github.com (via custom ssh options)"
    #expect(popup("push to demo on " + host, host: host).title.contains(host))
}

@Test func sshVerificationIsNotSigning() {
    var client = Proc(pid: 1, ppid: 0, started: .now, name: "ssh-keygen")
    client.exe = "/usr/bin/ssh-keygen"
    client.argv = ["ssh-keygen", "-Y", "verify", "-n", "git"]
    #expect(Tool(client).action == nil)
}

@Test @MainActor func customAppearance() {
    let name = "BlinkerTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(0x112233, forKey: "popup.icon.Signing")
    defaults.set(0x556677, forKey: "popup.icon.Fetch and download")
    let palette = PopupColors(defaults)
    #expect(palette.color(.commit) == palette.color(.tag))
    #expect(palette.color(.commit).redComponent < 0.1)
    #expect(palette.color(.download) == palette.color(.fetch))
    #expect(palette.color(.download).redComponent < 0.4)
    palette.set(.white, for: .commit)
    palette.setInk(.red, for: .commit)
    palette.setSymbol("tag.fill", for: .commit)
    let saved = PopupColors(defaults)
    #expect(saved.color(.commit) != saved.color(.tag))
    #expect(saved.ink(.commit)?.redComponent == 1 && saved.ink(.tag) == nil)
    #expect(saved.symbol(.commit) == "tag.fill" && saved.symbol(.tag) == nil)
    saved.setSymbol("invalid.symbol", for: .commit)
    #expect(saved.symbol(.commit) == "tag.fill")
    saved.resetIcons()
    #expect(saved.symbol(.commit) == nil && saved.ink(.commit) != nil)
    saved.setSymbol("key.fill", for: .tunnel)
    saved.reset(.commit)
    #expect(saved.ink(.commit) == nil && saved.color(.commit) != saved.color(.tag))
    saved.reset()
    #expect(saved.symbol(.tunnel) == "key.fill" && saved.symbol(.ssh) == nil)
    #expect(PopupColors(defaults).color(.tag) == saved.color(.commit))
    #expect(PopupColors.automaticInk(.white) == .black)
    #expect(PopupColors.automaticInk(.black) == .white)
}

@Test func idleSSHProbesStop() {
    var probes = SSHProbeSchedule()
    #expect(probes.delay(helperOpen: false, fallback: false) == nil)
    probes.clientChanged()
    for _ in 0..<3 {
        #expect(probes.delay(helperOpen: false, fallback: false) == 0.015)
        probes.timerFired()
    }
    #expect(probes.delay(helperOpen: false, fallback: false) == nil)
    #expect(probes.delay(helperOpen: true, fallback: false) == 0.05)
    #expect(probes.delay(helperOpen: false, fallback: true) == 0.05)
    probes.clientChanged()
    #expect(probes.delay(helperOpen: true, fallback: false) == 0.015)
}

@Test func reconnectRestartsConfirmation() {
    var probes = SSHProbeSchedule()
    probes.clientChanged()
    probes.timerFired()
    probes.timerFired()
    probes.clientChanged()
    probes.timerFired()
    #expect(probes.delay(helperOpen: false, fallback: false) == 0.015)
    probes = SSHProbeSchedule()
    #expect(probes.delay(helperOpen: false, fallback: false) == nil)
}
