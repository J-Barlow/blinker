import Foundation
import IOKit.hid

// CTAP 2.1 §11.2. Only read the HID header and the keepalive status.
// Never copy, log or persist credential data. Ignore continuation packets.
struct FIDOEvent: Equatable {
    let channel: UInt32
    let waiting: Bool

    init?(_ bytes: UnsafeBufferPointer<UInt8>) {
        guard bytes.count >= 8, bytes[4] & 0x80 != 0 else { return nil }
        channel = bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        if bytes[4] == 0xbb {
            guard bytes[5] == 0, bytes[6] == 1, [1, 2].contains(bytes[7]) else { return nil }
            waiting = bytes[7] == 2
        } else {
            waiting = false // response on this channel
        }
    }
}

/// Retry briefly while a client is opening. The 50 ms fallback is limited to
/// an active helper or a device whose IOKit interest registration failed.
struct SSHProbeSchedule {
    private var remaining = 0

    mutating func clientChanged() { remaining = 3 }
    mutating func timerFired() { remaining = max(0, remaining - 1) }

    func delay(helperOpen: Bool, fallback: Bool) -> TimeInterval? {
        if remaining > 0 { return 0.015 }
        return helperOpen || fallback ? 0.05 : nil
    }
}

// Channel numbers are scoped to a physical HID interface. The callback
// sender is used only as an opaque identity while the device is attached.
struct HIDChannel: Hashable {
    let device: UInt
    let channel: UInt32
}

struct HIDWaits {
    private var channels: [HIDChannel: Date] = [:]
    var isEmpty: Bool { channels.isEmpty }
    mutating func receive(_ event: FIDOEvent, device: UInt) {
        channels[HIDChannel(device: device, channel: event.channel)] = event.waiting ? Date() : nil
    }
    func belongs(to device: UInt) -> Bool {
        !channels.isEmpty && channels.keys.allSatisfy { $0.device == device }
    }
    mutating func detach(_ device: UInt) {
        channels = channels.filter { $0.key.device != device }
    }
    mutating func expire() {
        channels = channels.filter { $0.value.timeIntervalSinceNow > -0.7 }
    }
}

@MainActor
final class FIDOWatcher {
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    private var pending = HIDWaits()
    private var timeout: Timer?
    private var port: IONotificationPortRef?
    private var interests: [UInt: io_object_t] = [:]
    private var sshTimer: Timer?
    private var probes = SSHProbeSchedule()
    private var running = false
    var presenceChanged: ((Bool) -> Void)?
    var connected: Bool { !interests.isEmpty }
    private let sshChanged: (Set<pid_t>) -> Void
    private var ssh = StableObservation<Set<pid_t>>()
    private let helpers = Set(["/usr/libexec/ssh-sk-helper",
        "/opt/homebrew/opt/openssh/libexec/ssh-sk-helper",
        "/usr/local/opt/openssh/libexec/ssh-sk-helper"].map {
            URL(fileURLWithPath: $0).resolvingSymlinksInPath().path
        })

    // Only consider clients of a matched YubiKey. Never attribute one key's
    // keepalive to another key's client when several devices are attached.
    private func clients(sshOnly: Bool) -> Set<pid_t> {
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
              sshOnly || devices.count == 1 else { return [] }
        var result = Set<pid_t>()
        for device in devices {
            if !sshOnly {
                let id = UInt(bitPattern: ObjectIdentifier(device))
                guard pending.belongs(to: id) else { return [] }
            }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(IOHIDDeviceGetService(device), kIOServicePlane,
                                                  &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            while true {
                let child = IOIteratorNext(children)
                guard child != 0 else { break }
                defer { IOObjectRelease(child) }
                guard let owner = IORegistryEntryCreateCFProperty(child, "IOUserClientCreator" as CFString,
                        nil, 0)?.takeRetainedValue() as? String,
                      owner.hasPrefix("pid "), !sshOnly || owner.hasSuffix(", ssh-sk-helper"),
                      let pid = Int32(owner.dropFirst(4).prefix(while: { $0.isNumber })),
                      pid > 1, pid != getpid(),
                      !sshOnly || helpers.contains(Processes.executable(pid)) else { continue }
                result.insert(pid)
            }
        }
        return result
    }

    func connectedClients() -> Set<pid_t> { clients(sshOnly: false) }

    private let changed: (Bool) -> Void

    init(sshChanged: @escaping (Set<pid_t>) -> Void, changed: @escaping (Bool) -> Void) {
        self.sshChanged = sshChanged
        self.changed = changed
    }

    func start() -> Bool {
        if running { stop() }
        // Shared access to Yubico FIDO interfaces only. No keyboard or OTP input.
        IOHIDManagerSetDeviceMatching(manager, ["VendorID": 0x1050,
            "PrimaryUsagePage": 0xf1d0, "PrimaryUsage": 1] as CFDictionary)
        running = true
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let notifications = IONotificationPortCreate(kIOMainPortDefault) {
            if let source = IONotificationPortGetRunLoopSource(notifications)?.takeUnretainedValue() {
                port = notifications
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            } else {
                IONotificationPortDestroy(notifications)
            }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<FIDOWatcher>.fromOpaque(context).takeUnretainedValue().attach(device)
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<FIDOWatcher>.fromOpaque(context).takeUnretainedValue().detach(device)
            }
        }, context)
        IOHIDManagerRegisterInputReportCallback(manager, { context, result, sender, _, _, bytes, count in
            guard result == kIOReturnSuccess, let context, let sender, count >= 8,
                  let event = FIDOEvent(UnsafeBufferPointer(start: bytes, count: count)) else { return }
            let id = UInt(bitPattern: sender)
            MainActor.assumeIsolated {
                Unmanaged<FIDOWatcher>.fromOpaque(context).takeUnretainedValue().receive(event, device: id)
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let opened = IOHIDManagerOpen(manager, 0) == kIOReturnSuccess
        if let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
            for device in devices { attach(device) }
        }
        return opened
    }

    private func attach(_ device: IOHIDDevice) {
        let id = UInt(bitPattern: ObjectIdentifier(device))
        guard running, interests[id] == nil else { return }
        var token: io_object_t = 0
        if let port {
            let result = IOServiceAddInterestNotification(port, IOHIDDeviceGetService(device),
                kIOGeneralInterest, { context, _, _, _ in
                    guard let context else { return }
                    MainActor.assumeIsolated {
                        Unmanaged<FIDOWatcher>.fromOpaque(context).takeUnretainedValue().clientChanged()
                    }
                }, Unmanaged.passUnretained(self).toOpaque(), &token)
            if result != KERN_SUCCESS { token = 0 }
        }
        // A zero token limits the polling fallback to devices with failed registration.
        interests[id] = token
        clientChanged()
        if interests.count == 1 { presenceChanged?(true) }
    }

    private func detach(_ device: IOHIDDevice) {
        let id = UInt(bitPattern: ObjectIdentifier(device))
        if let token = interests.removeValue(forKey: id), token != 0 {
            IOObjectRelease(token)
        }
        if interests.isEmpty {
            clearWaits()
            presenceChanged?(false)
        } else {
            if !pending.isEmpty {
                pending.detach(id)
                if pending.isEmpty {
                    timeout?.invalidate()
                    timeout = nil
                    changed(false)
                }
            }
            clientChanged()
        }
    }

    // The open event can precede the registry entry. Sample immediately, then
    // confirm the owner after a short delay. No regular work between requests.
    private func clientChanged() {
        guard running, !interests.isEmpty else { return }
        probes.clientChanged()
        checkSSH()
    }

    private func checkSSH() {
        let active = clients(sshOnly: true)
        if ssh.observe(active.isEmpty ? nil : active) {
            sshChanged(ssh.active ?? [])
        }
        guard sshTimer == nil else { return }
        guard let interval = probes.delay(helperOpen: !active.isEmpty,
                                          fallback: interests.values.contains(0)) else { return }
        let timer = Timer(fire: Date(timeIntervalSinceNow: interval), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running else { return }
                self.sshTimer = nil
                self.probes.timerFired()
                self.checkSSH()
            }
        }
        sshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func clearWaits() {
        sshTimer?.invalidate()
        sshTimer = nil
        probes = SSHProbeSchedule()
        timeout?.invalidate()
        timeout = nil
        if !pending.isEmpty { pending = HIDWaits(); changed(false) }
        if ssh.observe(nil) { sshChanged([]) }
    }

    func stop() {
        guard running else { return }
        running = false
        for token in interests.values where token != 0 { IOObjectRelease(token) }
        interests.removeAll()
        if let port { IONotificationPortDestroy(port); self.port = nil }
        clearWaits()
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, 0)
    }

    private func receive(_ event: FIDOEvent, device: UInt) {
        guard running, interests[device] != nil else { return }
        let idle = pending.isEmpty
        pending.receive(event, device: device)
        if idle != pending.isEmpty {
            changed(!pending.isEmpty)
            if idle && sshTimer == nil { clientChanged() }
        }
        if pending.isEmpty { timeout?.invalidate(); timeout = nil }
        // Unplug or lost final response. Normal keepalives arrive every ~100 ms.
        if !pending.isEmpty && timeout == nil {
            let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    self.pending.expire()
                    if self.pending.isEmpty {
                        timer.invalidate()
                        self.timeout = nil
                        self.changed(false)
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            timeout = timer
        }
    }
}
