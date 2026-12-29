import Foundation

// A FIDO keepalive carries no site or operation. A process holding the device
// is a clue, not proof that it sent the request.
enum TouchReason {
    static func fido(_ clients: Set<pid_t>) -> Activity {
        guard clients.count == 1, let pid = clients.first else {
            return Activity(kind: .fido, title: "YubiKey tap requested", detail: clients.isEmpty ? "Source unknown." :
                "Several apps have the key open.")
        }
        let path = Processes.executable(pid)
        guard !path.isEmpty else { return Activity(kind: .fido, title: "YubiKey tap requested", detail: "Source unknown.") }
        let name = Requests.appName(path)
        let table = Processes.table()
        let chain = table[pid].map { Requests.ancestry(of: $0, procs: table) } ?? []
        let attribution = Requests.attribution(chain)
        let directAgent = Requests.agent(Array(chain.prefix(1)))
        guard let label = name ?? (directAgent == nil ? nil : attribution.label) else {
            return .unknown(.fido, "An unidentified process has the key open.")
        }
        let source = Sanitize.clean(Sanitize.redactTokens(label), limit: 42)
        return Activity(kind: .fido, title: "YubiKey tap requested",
                        detail: "\(source) has the key open", agent: attribution.agent,
                        artwork: SourceArtwork.origin(chain) ?? SourceArtwork.applicationPath(path),
                        matchApp: source)
    }

    static func ssh(_ helpers: Set<pid_t>) -> Activity {
        let table = Processes.table()
        guard helpers.count == 1, let pid = helpers.first,
              let helper = table[pid], helper.name == "ssh-sk-helper",
              let parent = table[helper.ppid], parent.started <= helper.started else {
            return .unknown(.ssh, "Blinker can’t identify the SSH app.")
        }
        let client = Processes.detailed(parent)
        let tool = Tool(client)
        guard tool.nameMatchesExecutable, Tool.isKnownLocation(client.exe) else {
            return .unknown(.ssh, "Unrecognized SSH app.")
        }
        guard tool.kind == .ssh || tool.kind == .sshKeygen else {
            return .unknown(.ssh, "SSH via \(Sanitize.clean(client.exe.basename, limit: 40)) • Destination unknown.")
        }
        let request = Requests.describe(parent, procs: table)
        guard Processes.table()[pid]?.started == helper.started else { return Activity(kind: .ssh, title: "SSH request ended", detail: "The app disconnected.", unidentifiedPurpose: true, warning: true) }
        return describe(request, client: client)
    }

    static func describe(_ request: Request, client: Proc) -> Activity {
        let args = client.argv
        var action = request.title
        var operation: IconRole?
        if Tool(client).kind == .ssh, args.dropFirst().first == "-N",
                  args.contains("-L"), let host = request.host {
            operation = .tunnel
            action = "Open an SSH tunnel to \(host)"
        }
        var result = Activity.request(request, action: action, via: .ssh)
        if let operation { result.operation = operation }
        return result
    }
}
