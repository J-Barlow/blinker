import AppKit

@MainActor
final class TouchBanner {
    private var panels: [NSPanel] = []
    private lazy var missingSource = NSImage(systemSymbolName: "questionmark", accessibilityDescription: "Unknown app")?
        .withSymbolConfiguration(.init(pointSize: 17, weight: .semibold))
    private var loading: SourceArtwork?
    private var testing = false
    var hiddenForPrivacy = false {
        didSet {
            if hiddenForPrivacy {
                preview?.invalidate()
                testing = false
                panels.forEach { $0.orderOut(nil) }
            } else if oldValue { render() }
        }
    }
    private var sampleRole: IconRole?
    private var sampleAlert: CustomAlert?
    private let colors = PopupColors()

    private var keepPrepared = false
    private var prepared = false
    func updateColors() {
        prepared = false
        if activity == nil && !testing {
            if keepPrepared { prepare() } else { releaseIfIdle() }
        } else { render() }
    }
    private var preview: Timer?
    var activity: Activity? { didSet { if activity != oldValue { render() } } }

    private var screenFrames: [NSRect] = []

    func releaseIfIdle() {
        keepPrepared = false
        guard activity == nil, !testing else { return }
        panels.removeAll()
        prepared = false
        screenFrames = []
    }

    func reposition() {
        guard !panels.isEmpty, screenFrames != NSScreen.screens.map(\.visibleFrame) else { return }
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        prepared = false
        if keepPrepared && activity == nil && !testing { prepare() } else { render() }
    }

    func test(_ role: IconRole? = nil, custom: CustomAlert? = nil) {
        guard !hiddenForPrivacy else { return }
        sampleRole = role
        sampleAlert = custom
        testing = true
        render()
        preview?.invalidate()
        preview = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.testing = false; self?.render() }
        }
    }

    // Build the initial panel and lay out the first message without ever ordering
    // a test window on screen. The first hardware callback only needs to show it.
    func prepare() {
        keepPrepared = true
        guard !prepared, activity == nil, !testing else { return }
        render(preparing: true)
    }

    private func render(preparing: Bool = false) {
        guard !hiddenForPrivacy else { return }
        let initial = preparing ? Activity.checking(.fido) : nil
        guard let message = initial ?? activity?.popup ?? (testing ? Activity(kind: .fido, title: sampleAlert?.name ?? "Blinker test",
                detail: sampleRole?.rawValue ?? "This is a preview.", artwork: .application("/System/Applications/Utilities/Terminal.app")) : nil) else {
            for panel in panels where panel.isVisible { panel.orderOut(nil) }
            // Clear the previous source and reason while hidden. The next FIDO
            // keepalive can use this prepared panel without another layout.
            if keepPrepared { prepare() } else { releaseIfIdle() }
            return
        }
        if !preparing && prepared && message.checking && message.kind == .fido {
            for panel in panels where !panel.isVisible { panel.orderFrontRegardless() }
            return
        }
        prepared = preparing
        if panels.isEmpty {
            screenFrames = NSScreen.screens.map(\.visibleFrame)
            for area in screenFrames {
                let frame = NSRect(x: round(area.midX - 208), y: area.maxY - 148, width: 416, height: 126)
                let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
                panel.canBecomeVisibleWithoutLogin = false
                panel.level = .statusBar
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
                panel.hidesOnDeactivate = false
                panel.ignoresMouseEvents = true
                panel.animationBehavior = .none
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = true
                let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
                view.wantsLayer = true
                view.layer?.cornerRadius = 18
                view.layer?.backgroundColor = NSColor(srgbRed: 0.07, green: 0.09, blue: 0.11, alpha: 1).cgColor
                for tag in [4, 5] {
                    let badge = NSImageView(frame: .zero)
                    badge.wantsLayer = true
                    badge.imageScaling = .scaleProportionallyUpOrDown
                    badge.tag = tag
                    badge.layer?.cornerRadius = tag == 4 ? 12 : 19
                    badge.layer?.masksToBounds = true
                    view.addSubview(badge)
                }
                for tag in 1...2 {
                    let label = NSTextField(wrappingLabelWithString: "")
                    label.tag = tag
                    label.font = .systemFont(ofSize: tag == 1 ? 16 : 14,
                                             weight: tag == 1 ? .semibold : .regular)
                    label.textColor = tag == 1 ? .white : NSColor(white: 0.88, alpha: 1)
                    label.maximumNumberOfLines = 0
                    label.lineBreakMode = .byWordWrapping
                    label.cell?.wraps = true
                    label.cell?.truncatesLastVisibleLine = false
                    view.addSubview(label)
                }
                panel.contentView = view
                panels.append(panel)
            }
        }
        let role = !preparing && activity == nil ? sampleRole ?? .fido : message.iconRole
        let customID = !preparing && activity == nil ? sampleAlert?.id : message.customID
        let palette = customID.map { colors.scoped($0) } ?? colors
        let fill = palette.color(role)
        let foreground = palette.ink(role) ?? PopupColors.automaticInk(fill)
        let glyph = palette.image(role)
        let source = message.artwork
        let image = source?.cached
        if let source, image == nil, loading != source {
            loading = source
            Task { [weak self] in
                let loaded = await Task.detached(priority: .userInitiated) { source.load() != nil }.value
                guard let self, self.loading == source else { return }
                self.loading = nil
                if loaded, self.activity?.artwork == source || (self.testing && self.activity == nil) { self.render() }
            }
        }
        for panel in panels {
            guard let view = panel.contentView,
                  let heading = view.viewWithTag(1) as? NSTextField,
                  let body = view.viewWithTag(2) as? NSTextField,
                  let purpose = view.viewWithTag(4) as? NSImageView,
                  let app = view.viewWithTag(5) as? NSImageView else { continue }
            let tagged = message.caution != nil && !message.cancelled
            if tagged && view.viewWithTag(6) == nil {
                let tag = NSTextField(labelWithString: "⚠ Warning")
                tag.tag = 6
                tag.font = .systemFont(ofSize: 11, weight: .semibold)
                tag.textColor = NSColor(srgbRed: 1, green: 0.8, blue: 0.36, alpha: 1)
                tag.alignment = .center
                tag.wantsLayer = true
                tag.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.17).cgColor
                tag.layer?.cornerRadius = 8
                view.addSubview(tag)
            }
            view.viewWithTag(6)?.isHidden = !tagged
            if let tag = view.viewWithTag(6) as? NSTextField, let caution = message.caution {
                tag.stringValue = "⚠ " + (caution.hasPrefix("Warning: ") ? String(caution.dropFirst(9)) : caution)
                tag.lineBreakMode = .byTruncatingTail
            }
            heading.stringValue = message.title
            body.stringValue = message.detail
            purpose.layer?.backgroundColor = fill.cgColor
            purpose.layer?.borderWidth = role == .unknown ? 1 : 0
            purpose.layer?.borderColor = NSColor(srgbRed: 136/255, green: 147/255, blue: 162/255, alpha: 1).cgColor
            purpose.image = glyph
            purpose.imageScaling = .scaleProportionallyDown
            purpose.contentTintColor = foreground
            app.layer?.backgroundColor = NSColor(white: 0.17, alpha: 1).cgColor
            app.image = image ?? missingSource
            app.imageScaling = image == nil ? .scaleProportionallyDown : .scaleProportionallyUpOrDown
            app.contentTintColor = image == nil ? NSColor(white: 0.72, alpha: 1) : nil
            let width: CGFloat = 284
            let bounds = NSRect(x: 0, y: 0, width: width, height: 10000)
            func height(_ label: NSTextField) -> CGFloat {
                ceil(label.cell?.cellSize(forBounds: bounds).height ?? 24) + 2
            }
            let h1 = height(heading), h2 = height(body)
            let contentHeight = max(76, h1 + h2 + 26)
            let total = contentHeight + (tagged ? 22 : 0)
            let y = floor((contentHeight - h1 - h2 - 3) / 2)
            var frame = panel.frame
            frame.origin.y = frame.maxY - total
            frame.size.height = total
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            heading.frame = NSRect(x: 116, y: y + h2 + 3, width: width, height: h1)
            body.frame = NSRect(x: 116, y: y, width: width, height: h2)
            let iconY = floor(contentHeight / 2)
            view.viewWithTag(6)?.frame = NSRect(x: 14, y: total - 27, width: 386, height: 19)
            purpose.frame = NSRect(x: 14, y: iconY - 22, width: 44, height: 44)
            app.frame = NSRect(x: 66, y: iconY - 19, width: 38, height: 38)
            if preparing {
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                panel.displayIfNeeded()
            } else if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }
}
