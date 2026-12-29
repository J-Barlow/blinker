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

struct DesktopPrivacy {
    enum Reason { case locked, asleep, inactive }
    private var reasons: Set<Reason> = []

    // A wake event must never override a lock or an inactive login session.
    mutating func update(_ reason: Reason, active: Bool, sessionUnlocked: Bool) -> Bool {
        if active { reasons.insert(reason) } else { reasons.remove(reason) }
        return !reasons.isEmpty || !sessionUnlocked
    }

    static func permitsNotification(_ setting: UNNotificationSetting, hidden: Bool) -> Bool {
        !hidden && setting == .disabled
    }

    static var unlocked: Bool {
        guard let state = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return state[kCGSessionOnConsoleKey] as? Bool == true &&
            state[kCGSessionLoginDoneKey] as? Bool == true &&
            state["CGSSessionScreenIsLocked"] as? Bool != true
    }
}

/// One touch wait, kept in memory only. Nothing is written to disk.
struct Wait: Identifiable {
    var id = UUID()
    var interrupted = false
    let began: Date
    var ended: Date?
    var activity: Activity?
    /// Every program connected to the key's agent when the wait began, newest first.
    var requests: [Request] = []
    var looked = false
    var stopped: Set<UUID> = []

    mutating func interrupt() {
        interrupted = true
        requests.removeAll()
    }

    func historySnapshot(at date: Date) -> Wait {
        var copy = self
        copy.id = UUID()
        copy.ended = date
        copy.activity = Activity.card(self)
        return copy
    }

    // Every connected client remains a candidate regardless of process age.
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
    @Published private(set) var problem: String? {
        didSet {
            if oldValue != problem { updateMonitoringNotice() }
        }
    }
    /// macOS has notifications for Blinker turned off, so nothing would appear.
    @Published private(set) var notificationsOff = false
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchAtLoginNote: String?
    @Published private(set) var stopFailed: UUID?
    @Published var alertPrivacy = AlertPrivacy(rawValue: UserDefaults.standard.string(forKey: "alertPrivacy") ?? "") ?? .standard {
        didSet {
            UserDefaults.standard.set(alertPrivacy.rawValue, forKey: "alertPrivacy")
            refreshAlerts()
        }
    }
    @Published var notify: Bool { didSet { UserDefaults.standard.set(notify, forKey: "notify"); refreshAlerts() } }
    @Published var sound: Bool { didSet { UserDefaults.standard.set(sound, forKey: "sound") } }
    let blink = Blink()
    /// Set by StatusBar: opens the menu (when a notification is clicked).
    var onOpenMenu: (() -> Void)?
    var onHideMenu: (() -> Void)?
    var canShowMenu: Bool { !banner.hiddenForPrivacy && DesktopPrivacy.unlocked }
    private var desktop = DesktopPrivacy()
    private var unavailableID: UUID?
    private var lastTest: String?
    private var privacyObservers: [(NotificationCenter, NSObjectProtocol)] = []
    private var privacyGeneration = 0

    private func observeDesktop() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ reason: DesktopPrivacy.Reason, hide: Bool) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let hidden = self.desktop.update(reason, active: hide, sessionUnlocked: DesktopPrivacy.unlocked)
                    self.setHidden(hidden)
                }
            }
            privacyObservers.append((center, token))
        }
        observe(distributed, .init("com.apple.screenIsLocked"), .locked, hide: true)
        observe(distributed, .init("com.apple.screenIsUnlocked"), .locked, hide: false)
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification, .inactive, hide: true)
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification, .inactive, hide: false)
        observe(workspace, NSWorkspace.screensDidSleepNotification, .asleep, hide: true)
        observe(workspace, NSWorkspace.screensDidWakeNotification, .asleep, hide: false)
        setHidden(!DesktopPrivacy.unlocked)
    }

    private func setHidden(_ hidden: Bool) {
        guard banner.hiddenForPrivacy != hidden else { return }
        privacyGeneration += 1
        banner.hiddenForPrivacy = hidden
        if hidden {
            onHideMenu?()
            lastTest = nil
            unavailableID = nil
            center.removeAllPendingNotificationRequests()
            center.removeAllDeliveredNotifications()
        }
        refreshAlerts()
    }

    private func isCurrentNotice(_ id: String) -> Bool {
        id == notificationID?.uuidString || id == unavailableID?.uuidString || id == lastTest
    }

    private func showFallback(_ id: String, activity: Activity?) {
        guard isCurrentNotice(id), canShowMenu else { return }
        if let activity { banner.activity = activity }
        else if id == lastTest { banner.test() }
        // Monitoring failures remain visible in the status icon and menu.
    }

    private func deliver(_ request: UNNotificationRequest, fallback: Activity? = nil) {
        guard !banner.hiddenForPrivacy else { return }
        let generation = privacyGeneration
        let id = request.identifier
        Task { [weak self] in
            guard let self else { return }
            let settings = await center.notificationSettings()
            guard generation == privacyGeneration, isCurrentNotice(id), canShowMenu else { return }
            guard DesktopPrivacy.permitsNotification(settings.lockScreenSetting, hidden: banner.hiddenForPrivacy),
                  settings.authorizationStatus == .authorized, settings.alertSetting == .enabled else {
                showFallback(id, activity: fallback)
                return
            }
            do { try await center.add(request) }
            catch {
                log.error("Notification delivery failed")
                showFallback(id, activity: fallback)
                return
            }
            if generation != privacyGeneration || !isCurrentNotice(id) || !canShowMenu {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                center.removeDeliveredNotifications(withIdentifiers: [id])
            }
        }
    }

    let customAlerts = CustomAlerts()
    var editCustomAlert: ((AlertMatch) -> Void)?

    func customAlertChanged() {
        objectWillChange.send()
        refreshAlerts()
        banner.updateColors()
    }

    private let banner = TouchBanner()
    @Published private(set) var fidoWaiting = false
    @Published private(set) var fidoUnavailable = false {
        didSet { if oldValue != fidoUnavailable { updateMonitoringNotice() } }
    }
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
    private var postedRequest: UUID?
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
        let card = current.map { Activity.card($0, privacy: alertPrivacy) }
        let items = [sshDetail, fidoDetail, card].compactMap { $0 }
        let hardware = sshDetail != nil || fidoWaiting || card != nil
        let combined = Activity.combined(items, muted: [])
        var visible: Activity?
        if banner.hiddenForPrivacy { visible = nil }
        else if let sshDetail, !sshDetail.checking, alertPrivacy != .detailed {
            // Reduce SSH before grouping. FIDO has no project or destination.
            visible = Activity.combined([sshDetail.displayed(alertPrivacy), fidoDetail, card].compactMap { $0 }, muted: muted)
        } else { visible = muted.isEmpty ? combined : Activity.combined(items, muted: muted) }
        if let resolved = visible, !resolved.checking, !customAlerts.rules.isEmpty {
            visible = customAlerts.applying(to: resolved)
        }
        if popups { banner.activity = visible }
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
        let candidate = target != nil && items.count == 1 && current?.stopped.isEmpty == true ? current?.likely : nil
        if !popups && (target == nil || target != posted) { banner.activity = nil }
        guard target != posted || candidate?.id != postedRequest else { return }
        postedRequest = candidate?.id
        if let notificationID { withdraw(notificationID) }
        notificationID = nil
        posted = target
        guard let target, !target.checking else { return }
        let id = UUID()
        notificationID = id
        let content = UNMutableNotificationContent()
        let notice = target.notice
        content.title = notice.title
        content.body = notice.body
        // Keep all process identity in memory. Only the random notice ID
        // crosses into Notification Center.
        if candidate != nil { content.categoryIdentifier = Self.category }
        deliver(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil), fallback: target)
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
        observeDesktop()
        refreshAlerts()
        fido.presenceChanged = { [weak self] _ in self?.prepareBanner() }
        if !UserDefaults.standard.bool(forKey: "configuredLogin") {
            UserDefaults.standard.set(true, forKey: "configuredLogin")
            if [.notRegistered, .notFound].contains(SMAppService.mainApp.status) { setLaunchAtLogin(true) }
        }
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

        fidoUnavailable = !fido.start()
        scheduleRecovery()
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

    private func updateMonitoringNotice() {
        clearUnavailable()
        guard let text = MonitoringNotice.message(card: problem, usb: fidoUnavailable) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Blinker monitoring interrupted"
        content.body = text
        let id = UUID()
        unavailableID = id
        deliver(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil))
    }

    private func clearUnavailable() {
        if let unavailableID { withdraw(unavailableID) }
        unavailableID = nil
    }

    func stop() {
        privacyObservers.forEach { $0.0.removeObserver($0.1) }
        privacyObservers.removeAll()
        setHidden(true)
        recovery?.invalidate()
        presence?.stop()
        presence = nil
        cardGeneration += 1
        watcher?.stop()
        watcher = nil
        current = nil
        fido.stop()
        refreshAlerts()
        clearUnavailable()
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
        switch event {
        case .interrupted:
            current?.interrupt()
            refreshAlerts()
        case .started:
            // CCID extension logs are shared by all smart-card readers.
            // Require a connected USB YubiKey before treating them as a wait.
            guard CardPresence.connected else { return }
            problem = nil
            let wait = Wait(began: Date(), stopped: current?.stopped ?? [])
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
        }
    }

    private func found(_ requests: [Request], for id: UUID) {
        if current?.id == id, current?.interrupted == false {
            current?.requests = requests
            current?.looked = true
            refreshAlerts()
            log.info("found \(requests.count, privacy: .public) connected programs; notify=\(self.notify, privacy: .public)")

            keepLooking(id)
        } else if let i = history.firstIndex(where: { $0.id == id && !$0.interrupted }) {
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
                guard let self, self.current?.id == id, self.current?.interrupted == false else { return }
                let requests = await Task.detached(priority: .utility) { Requests.current() }.value
                self.update(requests, for: id)
            }
        }
    }

    private func update(_ fresh: [Request], for id: UUID) {
        guard var wait = current, wait.id == id, !wait.interrupted else { return }
        guard wait.refreshRequests(fresh) else { return }
        if let prior = current, prior.likely != nil, prior.stopped.isEmpty,
           prior.likely?.id != wait.likely?.id {
            history = Array(([prior.historySnapshot(at: Date())] + history).prefix(Self.historyLimit))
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
        guard canShowMenu, let wait = current, !wait.interrupted, wait.requests.contains(request),
              let proc = Processes.table()[request.pid], // lists only your own processes
              proc.started == request.started,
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

    // Demo scenes use the same privacy rules as live notifications.
    nonisolated static func notificationText(_ wait: Wait) -> (title: String, body: String) {
        Activity.card(wait).notice
    }

    private func withdraw(_ id: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    func previewPopup(_ role: IconRole? = nil, custom: CustomAlert? = nil) { banner.test(role, custom: custom) }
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
        deliver(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let settings = await center.notificationSettings()
        let id = notification.request.identifier
        return await MainActor.run {
            guard isCurrentNotice(id), canShowMenu else { return [] }
            guard DesktopPrivacy.permitsNotification(settings.lockScreenSetting, hidden: banner.hiddenForPrivacy) else {
                showFallback(id, activity: id == notificationID?.uuidString ? posted : nil)
                return []
            }
            return [.banner, .sound]
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        await MainActor.run {
            guard isCurrentNotice(id), canShowMenu else { return }
            if action == UNNotificationDefaultActionIdentifier {
                onOpenMenu?()
                return
            }
            guard action == Self.stopAction, id == notificationID?.uuidString,
                  let wait = current, wait.stopped.isEmpty, let likely = wait.likely,
                  likely.id == postedRequest else { return }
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

