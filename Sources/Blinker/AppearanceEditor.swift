import SwiftUI

@MainActor
struct AppearanceEditor: View {
    @ViewState var role: IconRole
    let colors: PopupColors
    let store: Store

    let match: AlertMatch?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let match {
                CustomStyle(match: match, colors: colors, store: store, close: close)
            } else {
                Picker("Action", selection: $role) {
                    ForEach(IconRole.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                ActionStyle(role: role, colors: colors, store: store).id(role)
            }
        }
        .padding(20)
        .frame(width: 368)
        .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
private struct CustomStyle: View {
    let match: AlertMatch
    let colors: PopupColors
    let store: Store
    let close: () -> Void
    @ViewState var name: String
    @ViewState var saved: CustomAlert?

    init(match: AlertMatch, colors: PopupColors, store: Store, close: @escaping () -> Void) {
        self.match = match
        self.colors = colors
        self.store = store
        self.close = close
        let rule = store.customAlerts.rules[match]
        _saved = ViewState(initialValue: rule)
        _name = ViewState(initialValue: rule?.name ?? "")
    }

    var body: some View {
        Text(match.app + " · " + match.role.rawValue).font(.headline)
        Text("Applies to this app and action across all projects and sites. The name appears at every privacy level.")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            TextField("Alert name", text: $name)
            Button(saved == nil ? "Create" : "Rename") {
                store.customAlerts.save(match, name: name)
                saved = store.customAlerts.rules[match]
                name = saved?.name ?? ""
                store.customAlertChanged()
            }
            .disabled(Sanitize.clean(name, limit: 40).isEmpty || name == saved?.name)
            .keyboardShortcut(.defaultAction)
        }
        ActionStyle(role: match.role, colors: saved.map { colors.scoped($0.id) } ?? colors, store: store, custom: saved)
            .id(saved?.id).disabled(saved == nil)
        HStack {
            Button("Delete Alert", role: .destructive) {
                store.customAlerts.remove(match)
                store.customAlertChanged()
                close()
            }.disabled(saved == nil)
            Spacer()
            Button("Done", action: close)
        }
    }
}

@MainActor
private struct ActionStyle: View {
    let custom: CustomAlert?
    let role: IconRole
    let colors: PopupColors
    let store: Store
    @ViewState private var fill: NSColor
    @ViewState private var ink: NSColor?
    @ViewState private var symbol: String?

    init(role: IconRole, colors: PopupColors, store: Store, custom: CustomAlert? = nil) {
        self.custom = custom
        self.role = role
        self.colors = colors
        self.store = store
        _fill = ViewState(initialValue: colors.color(role))
        _ink = ViewState(initialValue: colors.ink(role))
        _symbol = ViewState(initialValue: colors.symbol(role))
    }

    private var foreground: NSColor { ink ?? PopupColors.automaticInk(fill) }

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: fill))
                if let image = colors.image(role) {
                    Image(nsImage: image).renderingMode(.template).foregroundStyle(Color(nsColor: foreground))
                }
            }
            .frame(width: 44, height: 44)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.5)))
            .padding(12)
            .background(Color(red: 0.07, green: 0.09, blue: 0.11), in: RoundedRectangle(cornerRadius: 16))

            VStack(alignment: .leading, spacing: 8) {
                ColorPicker("Tile color", selection: Binding(get: { Color(nsColor: fill) }, set: {
                    colors.set(NSColor($0), for: role)
                    fill = colors.color(role)
                    store.updateColors()
                }), supportsOpacity: false)
                HStack {
                    ColorPicker("Icon color", selection: Binding(get: { Color(nsColor: foreground) }, set: {
                        colors.setInk(NSColor($0), for: role)
                        ink = colors.ink(role)
                        store.updateColors()
                    }), supportsOpacity: false)
                    Toggle("Automatic", isOn: Binding(get: { ink == nil }, set: {
                        colors.setInk($0 ? nil : foreground, for: role)
                        ink = colors.ink(role)
                        store.updateColors()
                    }))
                }
            }
        }
        Divider()
        HStack {
            Text("Icon").font(.headline)
            Spacer()
            Button("Default icon") { select(nil) }.disabled(symbol == nil)
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 6) {
            ForEach(PopupColors.symbols, id: \.name) { option in
                if let icon = NSImage(systemSymbolName: option.name, accessibilityDescription: option.label) {
                    Button { select(option.name) } label: {
                        Image(nsImage: icon).font(.system(size: 17))
                            .frame(width: 44, height: 34)
                            .background(symbol == option.name ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.label)
                    .accessibilityAddTraits(symbol == option.name ? .isSelected : [])
                    .help(option.label)
                }
            }
        }
        Divider()
        HStack {
            Button("Reset this action") {
                colors.reset(role)
                fill = colors.color(role)
                ink = nil
                symbol = nil
                store.updateColors()
            }
            Spacer()
            Button("Preview popup") { store.previewPopup(role, custom: custom) }
        }
    }

    private func select(_ name: String?) {
        colors.setSymbol(name, for: role)
        symbol = name
        store.updateColors()
    }
}
