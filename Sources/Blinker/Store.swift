import AppKit
import Darwin
import IOKit
import Foundation
import OSLog
import ServiceManagement
import UserNotifications

/// What the app does, in `log stream --predicate 'subsystem == "io.github.guneysol.blinker"'`.
/// Event names and counts only: never commands, paths or names of programs.
let log = Logger(subsystem: "io.github.guneysol.blinker", category: "app")

/// One touch wait, kept in memory only. Nothing is written to disk.
struct Wait: Identifiable {
    let id = UUID()
    let began: Date
    var ended: Date?
    var activity: Activity?
    /// Every program connected to the key's agent when the wait began, newest first.
    var requests: [Request] = []
    var looked = false
    var stopped: Set<UUID> = []

    // Connection activity cannot be inferred from process age. Every connected client
    // remains a candidate, including long-running forwarded-agent clients.
    var fresh: [Request] { requests }
    var idle: [Request] { [] }
    var likely: Request? { requests.count == 1 ? requests[0] : nil }

    mutating func refreshRequests(_ fresh: [Request]) -> Bool {
        func key(_ r: Request) -> String { "\(r.pid)/\(r.started.timeIntervalSince1970)" }
        // Keep the same Request (and so its Stop state) for programs still connected.
        let known = Dictionary(requests.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        let merged = fresh.map { request in
            var updated = request
            if let old = known[key(request)] { updated.id = old.id }
            return updated
        }
        func description(_ r: Request) -> String {
            [key(r), r.headline, r.command, r.place ?? "", r.host ?? "", r.exe,
             r.warnings.joined(separator: "\n")].joined(separator: "\n")
        }
        guard merged.map(description) != requests.map(description) else { return false }
        requests = merged
        return true
    }

    var headline: String {
        if let likely { return likely.headline }
        if !looked { return "Checking who asked…" }
        if fresh.isEmpty { return "An unknown program is asking" }
        return "One of \(fresh.count) programs is asking"
    }

    /// "Claude Code: Push to acme/web", once per distinct asker, for when several connected at
    /// once. The touch goes to whichever one the agent is serving, which Blinker can't see.
    var askers: [String] {
        var seen: [String] = []
        for r in fresh {
            let line = "\(r.who ?? "A program"): \(r.title)"
            if !seen.contains(line) { seen.append(line) }
        }
        return seen
    }

    /// A one-line title for history rows: "Push to acme/web or Fetch from acme/api".
    var summary: String {
        if let likely { return likely.compactTitle }
        if fresh.isEmpty { return "Unknown program" }
        var titles: [String] = []
        for r in fresh where !titles.contains(r.compactTitle) { titles.append(r.compactTitle) }
        return titles.joined(separator: " or ")
    }
}

/// Flips while the key waits, so the menu bar icon blinks. Its own object, so the blink
/// redraws only the icon, never the menu.
@MainActor
final class Blink: ObservableObject {
    @Published private(set) var on = false
    private var timer: Timer?

    func start() {
        on = true
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.on.toggle() }
        }
        RunLoop.main.add(timer, forMode: .common) // keeps blinking while a menu is open
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        on = false
    }
}

@MainActor
final class Store: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var current: Wait?
    @Published private(set) var history: [Wait] = []
    @Published private(set) var problem: String?
    /// macOS has notifications for Blinker turned off, so nothing would appear.
    @Published private(set) var notificationsOff = false
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchAtLoginNote: String?
    @Published private(set) var stopFailed: UUID?
    @Published var notify: Bool { didSet { UserDefaults.standard.set(notify, forKey: "notify"); refreshAlerts() } }
    @Published var sound: Bool { didSet { UserDefaults.standard.set(sound, forKey: "sound") } }
    let blink = Blink()
    /// Set by StatusBar: opens the menu (when a notification is clicked).
    var onOpenMenu: (() -> Void)?
    private var lastTest: String?

    private let banner = TouchBanner()
    @Published private(set) var fidoWaiting = false
    @Published private(set) var fidoUnavailable = false
    @Published var popups = !UserDefaults.standard.bool(forKey: "disablePopups") {
        didSet {
            UserDefaults.standard.set(!popups, forKey: "disablePopups")
            refreshAlerts()
            prepareBanner()
        }
    }
    @Published private(set) var sshDetail: Activity?
    @Published private(set) var fidoDetail: Activity?
    @Published private(set) var activeAlert: Activity?
    @Published private(set) var hardwareActive = false
    @Published private(set) var muted = Set((UserDefaults.standard.stringArray(forKey: "mutedKinds") ?? []).compactMap(AlertKind.init(rawValue:)))
    private var began: [AlertKind: Date] = [:]
    private var chimed = false
    private var notificationID: UUID?
    private var posted: Activity?
    private var recovery: Timer?
    private lazy var chime: NSSound? = {
        let sound = NSSound(named: "Tink")
        sound?.volume = 0.4
        return sound
    }()

    func toggle(_ kind: AlertKind) {
        if !muted.insert(kind).inserted { muted.remove(kind) }
        UserDefaults.standard.set(muted.map(\.rawValue), forKey: "mutedKinds")
        refreshAlerts()
    }

    private func remember(_ channel: AlertKind, _ previous: Activity?) {
        guard let previous, let start = began.removeValue(forKey: channel) else { return }
        var entry = Wait(began: start)
        entry.ended = Date()
        entry.activity = previous.checking ? .unknown(channel, "Request ended before identification.") : previous
        history.insert(entry, at: 0)
        history = Array(history.prefix(Self.historyLimit))
    }

    private func refreshAlerts() {
        let card = current.map(Activity.card)
        let items = [sshDetail, fidoDetail, card].compactMap { $0 }
        let hardware = sshDetail != nil || fidoWaiting || card != nil
        let combined = Activity.combined(items, muted: [])
        let visible = muted.isEmpty ? combined : Activity.combined(items, muted: muted)
        banner.activity = popups ? visible : nil
        if activeAlert != combined { activeAlert = combined }
        if hardware != hardwareActive {
            // Start bright without briefly installing the dim icon first.
            if hardware { blink.start() }
            hardwareActive = hardware
            if !hardware { blink.stop() }
        }
        if !hardware { chimed = false }
        if let visible, hardware, !visible.checking,
           !visible.cancelled, !chimed {
            chimed = true
            if sound { chime?.play() }
        }
        let target = notify && !popups ? visible : nil
        guard target != posted else { return }
        if let notificationID { withdraw(notificationID) }
        notificationID = nil
        posted = target
        guard let target, !target.checking else { return }
        let id = UUID()
        notificationID = id
        let content = UNMutableNotificationContent()
        content.title = target.title
        content.body = target.detail
        if items.count == 1, let wait = current, let likely = wait.likely, wait.stopped.isEmpty {
            content.categoryIdentifier = Self.category
            content.userInfo = ["wait": wait.id.uuidString, "pid": Int(likely.pid),
                                "started": likely.started.timeIntervalSince1970]
        }
        center.add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil)) { [weak self] _ in
            Task { @MainActor in if self?.notificationID != id { self?.withdraw(id) } }
        }
    }

    private var sshLookup: Task<Void, Never>?
    private var fidoLookup: Task<Void, Never>?

    private lazy var fido: FIDOWatcher = FIDOWatcher(sshChanged: { [weak self] helpers in
        self?.showSSH(helpers)
    }) { [weak self] waiting in
        self?.showFIDO(waiting)
    }

    private func showSSH(_ helpers: Set<pid_t>) {
        sshLookup?.cancel()
        remember(.ssh, sshDetail)
        sshDetail = helpers.isEmpty ? nil : .checking(.ssh)
        if sshDetail != nil { began[.ssh] = Date() }
        refreshAlerts()
        guard !helpers.isEmpty else { return }
        sshLookup = Task { [weak self] in
            let reason = await Task.detached(priority: .userInitiated) { TouchReason.ssh(helpers) }.value
            guard !Task.isCancelled else { return }
            self?.sshDetail = reason
            self?.refreshAlerts()
        }
    }

    private func showFIDO(_ waiting: Bool) {
        fidoLookup?.cancel()
        remember(.fido, fidoDetail)
        fidoWaiting = waiting
        fidoDetail = waiting ? .checking(.fido) : nil
        if waiting { began[.fido] = Date() }
        refreshAlerts()
        guard waiting else { return }
        fidoLookup = Task { [weak self] in
            var last: Set<pid_t>?
            while !Task.isCancelled, let clients = self?.fido.connectedClients() {
                if clients != last {
                    let reason = await Task.detached(priority: .userInitiated) { TouchReason.fido(clients) }.value
                    guard !Task.isCancelled else { return }
                    self?.fidoDetail = reason
                    self?.refreshAlerts()
                    last = clients
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
    private var watcher: TouchWatcher?
    private var presence: CardPresence?
    private var cardGeneration = 0
    private let center = UNUserNotificationCenter.current()
    private static let historyLimit = 20
    nonisolated private static let category = "touch"
    nonisolated private static let stopAction = "stop"

    override init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: ["notify": true, "sound": false])
        notify = defaults.bool(forKey: "notify")
        sound = defaults.bool(forKey: "sound")
        super.init()
        if sound { _ = chime }
    }

    func start() {
        guard presence == nil else { return }
        refreshAlerts()
        fido.presenceChanged = { [weak self] _ in self?.prepareBanner() }
        fidoUnavailable = !fido.start()
        if !UserDefaults.standard.bool(forKey: "configuredLogin") {
            UserDefaults.standard.set(true, forKey: "configuredLogin")
            if [.notRegistered, .notFound].contains(SMAppService.mainApp.status) { setLaunchAtLogin(true) }
        }
        scheduleRecovery()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.banner.reposition() }
        }
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            // Stopping a process from the lock screen needs the Mac unlocked first.
            actions: [UNNotificationAction(identifier: Self.stopAction, title: "Stop", options: [.destructive, .authenticationRequired])],
            intentIdentifiers: [],
            hiddenPreviewsBodyPlaceholder: "YubiKey needs a touch",
            options: []
        )])
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            log.info("notifications allowed: \(granted, privacy: .public)")
        }
        center.removeAllDeliveredNotifications() // anything left from a previous run is stale

        let presence = CardPresence { [weak self] connected in self?.setCardConnected(connected) }
        self.presence = presence
        presence.start()
        // A burst of logd restarts (an update, a rough wake) can make the watcher give up.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.retry(); self?.restartHID() } }
    }

    private func prepareBanner() {
        if popups && (fido.connected || watcher != nil) {
            _ = Icons.green
            _ = IconRole.ssh.image
            _ = IconRole.card.image
            banner.prepare()
        } else {
            banner.releaseIfIdle()
        }
    }

    private func setCardConnected(_ connected: Bool) {
        guard connected != (watcher != nil) else { return }
        defer { prepareBanner() }
        cardGeneration += 1
        let generation = cardGeneration
        if connected {
            let listener = TouchWatcher { [weak self] event in
                guard let self, self.cardGeneration == generation else { return }
                self.handle(event)
            }
            watcher = listener
            listener.start()
        } else {
            watcher?.stop()
            watcher = nil
            problem = nil
            if current != nil { handle(.ended) }
            scheduleRecovery()
        }
    }

    private func scheduleRecovery() {
        recovery?.invalidate()
        recovery = nil
        guard fidoUnavailable || (problem.map { !$0.contains("admin") } ?? false) else { return }
        recovery = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.fidoUnavailable { self.restartHID() }
                if let problem = self.problem, !problem.contains("admin") { self.retry() }
            }
        }
    }

    private func restartHID() {
        fido.stop()
        fidoUnavailable = !fido.start()
        prepareBanner()
        scheduleRecovery()
    }

    func stop() {
        recovery?.invalidate()
        presence?.stop()
        presence = nil
        cardGeneration += 1
        watcher?.stop()
        watcher = nil
        fido.stop()
        banner.releaseIfIdle()
    }

    /// Starts watching again after it gave up. Does nothing while it's still watching.
    func retry() {
        guard problem != nil else { return }
        problem = nil
        watcher?.start()
    }

    /// Re-reads things that change outside the app: notification permission and login item.
    /// Called when the menu opens, never on a timer.
    func refresh() {
        center.getNotificationSettings { [weak self] settings in
            let off = settings.authorizationStatus == .denied
            Task { @MainActor in self?.notificationsOff = off }
        }
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        if status == .requiresApproval { launchAtLoginNote = "Allow Blinker in System Settings › Login Items." }
    }

    func setLaunchAtLogin(_ on: Bool) {
        launchAtLoginNote = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            launchAtLoginNote = "Couldn't change Launch at Login: \(error.localizedDescription)"
            log.error("Login registration error \((error as NSError).code, privacy: .public)")
        }
        if SMAppService.mainApp.status == .requiresApproval {
            launchAtLoginNote = "Allow Blinker in System Settings › Login Items."
            if NSApp.isActive { SMAppService.openSystemSettingsLoginItems() }
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func openNotificationSettings() {
        let url = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=io.github.guneysol.blinker"
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }

    private func handle(_ event: TouchWatcher.Event) {
        log.info("watcher event: \(String(describing: event), privacy: .public)")
        switch event {
        case .started:
            // CCID extension logs are shared by all smart-card readers.
            // Require a connected USB YubiKey before treating them as a wait.
            guard CardPresence.connected else { return }
            problem = nil
            let wait = Wait(began: Date())
            current = wait
            refreshAlerts()
            // Reading the process table touches the disk (for branch names), so keep it off the
            // main thread. The asker is blocked on the key, so it'll still be there.
            Task.detached(priority: .userInitiated) {
                let requests = Requests.current()
                await MainActor.run { self.found(requests, for: wait.id) }
            }
        case .ended:
            guard var wait = current else { return }
            wait.ended = Date()
            if wait.looked { wait.activity = Activity.card(wait) }
            current = nil
            stopFailed = nil
            refreshAlerts()
            history.insert(wait, at: 0)
            history = Array(history.prefix(Self.historyLimit))

        case .unavailable(let reason):
            problem = reason
            scheduleRecovery()
            let content = UNMutableNotificationContent()
            content.title = "Blinker stopped watching your key"
            content.body = reason
            center.add(UNNotificationRequest(identifier: "unavailable", content: content, trigger: nil))
        }
    }

    private func found(_ requests: [Request], for id: UUID) {
        if current?.id == id {
            current?.requests = requests
            current?.looked = true
            refreshAlerts()
            log.info("found \(requests.count, privacy: .public) connected programs; notify=\(self.notify, privacy: .public)")

            keepLooking(id)
        } else if let i = history.firstIndex(where: { $0.id == id }) {
            history[i].requests = requests // the wait was over before we finished looking
            history[i].looked = true
            let resolved = Activity.card(history[i])
            history[i].activity = resolved
        }
    }

    /// Back-to-back requests keep the key waiting without a pause, so they arrive as one long
    /// wait. While it lasts, look again every 250 ms (about 6 ms each time) and follow a
    /// change of asker, so the menu and notification never describe a request that's gone.
    private func keepLooking(_ id: UUID) {
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.current?.id == id else { return }
                let requests = await Task.detached(priority: .utility) { Requests.current() }.value
                self.update(requests, for: id)
            }
        }
    }

    private func update(_ fresh: [Request], for id: UUID) {
        guard var wait = current, wait.id == id else { return }
        guard wait.refreshRequests(fresh) else { return }
        if var prior = current, prior.likely != nil, prior.stopped.isEmpty,
           prior.likely?.id != wait.likely?.id {
            prior.ended = Date()
            prior.activity = Activity.card(prior)
            history = Array(([prior] + history).prefix(Self.historyLimit))
        }
        current = wait
        refreshAlerts()
        log.info("connected programs changed: now \(wait.requests.count, privacy: .public)")
        // Departures and changed descriptions matter just as much as arrivals.


    }

    // MARK: - Stopping a request

    /// Sends SIGTERM to a program connected to the key, only while the key is still waiting.
    /// Before signaling, it checks that the pid is still the same process (same start time, so a
    /// recycled pid is never hit), still yours, and still connected to the key's agent. An agent
    /// only listens on its socket and is never connected to one, so it can't be signaled.
    @discardableResult
    func stop(_ request: Request) -> Bool {
        stopFailed = nil
        guard let wait = current, wait.requests.contains(request),
              let proc = Processes.table()[request.pid], // lists only your own processes
              abs(proc.started.timeIntervalSince(request.started)) < 0.001,
              proc.pid > 1, proc.pid != getpid(),
              Requests.isConnected(proc.pid, to: Requests.agentSocketPaths()),
              kill(proc.pid, SIGTERM) == 0
        else {
            stopFailed = request.id
            return false
        }
        // SIGTERM delivery is not confirmation of exit. Keep showing Stopping until
        // the normal connection refresh removes the client.
        current?.stopped.insert(request.id)
        refreshAlerts()
        return true
    }

    func clearHistory() { history.removeAll() }

    /// Made-up requests for `--snapshot --demo`, so screenshots never show real projects.
    func showDemo(several: Bool = false, cancelled: Bool = false) {
        current = several ? Demo.several : Demo.live
        if cancelled, let id = current?.requests.first?.id { current?.stopped.insert(id) }
        history = Demo.history
    }

    // MARK: - Notifications

    /// Two short lines, readable at a glance: what's needed, then who wants what. A warning, if
    /// any, comes first so it can't be pushed out of view by a long name. The repo, branch,
    /// server and command stay in the menu: Notification Center keeps these on disk.
    nonisolated static func notificationText(_ wait: Wait) -> (title: String, body: String) {
        if !wait.stopped.isEmpty {
            return ("Cancellation requested",
                    "The key is still processing the request.")
        }
        let ask: String
        if wait.likely != nil || wait.askers.count == 1 {
            // One asker, or the same request twice: say it once.
            ask = wait.askers.first.map { wait.fresh.count > 1 ? "\($0) (\(wait.fresh.count) requests)" : $0 } ?? wait.headline
        } else if wait.askers.isEmpty {
            ask = wait.headline
        } else {
            // Several at once: the touch goes to one of them, so name them all, briefly.
            let shown = wait.askers.prefix(2).joined(separator: "\nor ")
            ask = wait.askers.count > 2 ? "\(shown)\nor \(wait.askers.count - 2) more" : shown
        }
        guard let warning = wait.fresh.lazy.flatMap(\.warnings).first else { return ("YubiKey needs a touch", ask) }
        return ("YubiKey activity", "\(warning)\n\(ask)")
    }

    private func withdraw(_ id: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    func previewPopup(_ role: IconRole? = nil) { banner.test(role) }
    func updateColors() { banner.updateColors() }
    func previewChime() { chime?.play() }

    func sendTest() {
        let content = UNMutableNotificationContent()
        content.title = "YubiKey needs a touch (test)"
        content.body = "This is a test. Your key isn't waiting."

        // A new identifier each time: re-adding one that's still in Notification Center only
        // replaces it silently, so a second test would show nothing.
        center.removeDeliveredNotifications(withIdentifiers: [lastTest].compactMap { $0 })
        let id = "test-\(UUID().uuidString)"
        lastTest = id
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
            if let error { log.error("couldn't post test notification: \(error.localizedDescription, privacy: .public)") }
            else { log.info("posted test notification") }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        // Clicking the notification itself opens Blinker's menu, to show who's asking.
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            await MainActor.run { onOpenMenu?() }
            return
        }
        guard response.actionIdentifier == Self.stopAction,
              let id = response.notification.request.content.userInfo["wait"] as? String else { return }
        await MainActor.run {
            // Only the wait that is still going, and only the single program it named. A banner
            // clicked after the touch, or after a new wait began, does nothing.
            guard notificationID?.uuidString == response.notification.request.identifier,
                  let wait = current, wait.id.uuidString == id, let likely = wait.likely,
                  response.notification.request.content.userInfo["pid"] as? Int == Int(likely.pid),
                  response.notification.request.content.userInfo["started"] as? Double == likely.started.timeIntervalSince1970
            else { return }
            stop(likely)
        }
    }
}

enum Demo {
    private static func request(_ who: String?, _ action: String, _ command: String, _ place: String?,
                                exe: String = "/usr/bin/ssh", known: Bool = true, ago: TimeInterval = 1) -> Request {
        Request(pid: 0, started: Date().addingTimeInterval(-ago), exe: exe, knownLocation: known, who: who,
                action: action, command: command, place: place,
                host: action.hasSuffix(" on github.com") ? "github.com" : nil)
    }

    static var live: Wait {
        Wait(began: Date().addingTimeInterval(-3), requests: [
            request("Claude Code", "fetch from acme/web on github.com", "git fetch origin",
                    "~/code/acme-web (feat/login)"),
        ], looked: true)
    }

    /// Two programs asking at once, plus an old idle connection.
    static var several: Wait {
        Wait(began: Date().addingTimeInterval(-3), requests: [
            request("Claude Code", "fetch from acme/web on github.com", "git fetch origin",
                    "~/code/acme-web (feat/login)"),
            request("Codex", "fetch from acme/api on github.com", "git fetch origin", "~/code/acme-api (main)", ago: 2),
            request("Ghostty", "fetch from acme/docs on github.com", "git fetch", "~/code/acme-docs (main)", ago: 1500),
        ], looked: true)
    }

    static var history: [Wait] {
        func past(_ minutes: Double, _ waited: Double, _ requests: [Request]) -> Wait {
            let began = Date().addingTimeInterval(-minutes * 60)
            return Wait(began: began, ended: began.addingTimeInterval(waited), requests: requests, looked: true)
        }
        return [
            past(4, 2, [request("Ghostty", "sign a commit", "git commit -m Add login form",
                                "~/code/acme-web (feat/login)", exe: "/opt/homebrew/Cellar/gnupg/2.4.8/bin/gpg")]),
            past(19, 6, [request("Cursor", "pull from origin", "git pull origin main", "~/code/acme-api (main)")]),
            past(52, 1, [request("Codex", "fetch from acme/docs on github.com", "git fetch --all", "~/code/acme-docs (main)")]),
        ]
    }
}

