import Foundation
import Testing
@testable import Blinker

// Opt in with BLINKER_BENCH=1 swift test -c release --filter alertLatency
@Test func alertLatency() {
    guard ProcessInfo.processInfo.environment["BLINKER_BENCH"] == "1" else { return }
    var wait = Wait(began: Date())
    wait.looked = true
    let r = Request(pid: 1, started: Date(), exe: "/usr/bin/git", knownLocation: true,
                    who: "Codex via T3 Code", action: "sign a commit", command: "", place: "demo (main)", gitSigning: true)
    wait.requests = [r]
    var many = wait
    many.requests.append(Request(pid: 2, started: Date(), exe: "/usr/bin/ssh", knownLocation: true,
                                 who: "Terminal", action: "push to demo on example.org", command: "", place: nil))
    var count = 0
    func measure(_ label: String, _ work: () -> Activity) {
        var samples = [Double]()
        for _ in 0..<41 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<500 { count &+= work().detail.utf8.count }
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 500000)
        }
        samples.sort()
        print("BENCH \(label) us/alert median \(samples[20]) p95 \(samples[38])")
    }
    measure("first") { Activity.combined([.checking(.fido)], muted: [])!.popup }
    measure("commit") { Activity.combined([.card(wait, privacy: .standard)], muted: [])!.popup }
    measure("multiple") { Activity.combined([.card(many, privacy: .standard)], muted: [])!.popup }
    #expect(count > 0)
}
