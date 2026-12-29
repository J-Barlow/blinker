import AppKit

let paths = Set(CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL.path })
let running = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.guneysol.blinker")
for app in running {
    guard let bundle = app.bundleURL?.standardizedFileURL, paths.contains(bundle.path),
          app.executableURL?.standardizedFileURL == bundle.appendingPathComponent("Contents/MacOS/Blinker") else { continue }
    if !app.isTerminated { _ = app.terminate() }
    let deadline = Date().addingTimeInterval(10)
    while !app.isTerminated && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    if !app.isTerminated {
        print("Quit Blinker and try again.")
        exit(1)
    }
}
