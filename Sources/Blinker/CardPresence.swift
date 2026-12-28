import Foundation
import IOKit

/// Watch just Yubico CCID interfaces. FIDO-only keys don't need a log stream.
@MainActor
final class CardPresence {
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private let changed: (Bool) -> Void

    init(changed: @escaping (Bool) -> Void) { self.changed = changed }

    private static func match() -> NSMutableDictionary {
        let criteria = IOServiceMatching("IOUSBHostInterface") as NSMutableDictionary
        criteria["IOPropertyMatch"] = ["idVendor": 0x1050, "bInterfaceClass": 11]
        return criteria
    }

    static var connected: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match())
        guard service != 0 else { return false }
        IOObjectRelease(service)
        return true
    }

    func start() {
        // Fall back to the original listener if notifications are unavailable.
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            changed(true)
            return
        }
        guard let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else {
            IONotificationPortDestroy(port)
            changed(true)
            return
        }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        for name in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, name, Self.match(), { context, iterator in
                guard let context else { return }
                MainActor.assumeIsolated {
                    let monitor = Unmanaged<CardPresence>.fromOpaque(context).takeUnretainedValue()
                    monitor.drain(iterator)
                    monitor.changed(CardPresence.connected)
                }
            }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
            guard result == KERN_SUCCESS else {
                stop()
                changed(true)
                return
            }
            iterators.append(iterator)
            drain(iterator)
        }
        changed(Self.connected)
    }

    private func drain(_ iterator: io_iterator_t) {
        while true {
            let next = IOIteratorNext(iterator)
            if next == 0 { return }
            IOObjectRelease(next)
        }
    }

    func stop() {
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators.removeAll()
        if let port { IONotificationPortDestroy(port); self.port = nil }
    }
}
