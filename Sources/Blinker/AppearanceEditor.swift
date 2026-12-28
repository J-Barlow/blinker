import SwiftUI

@MainActor
struct AppearanceEditor: View {
    @ViewState var role: IconRole
    let colors: PopupColors
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Action", selection: $role) {
                ForEach(IconRole.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            ActionStyle(role: role, colors: colors, store: store).id(role)
        }
        .padding(20)
        .frame(width: 368)
        .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
private struct ActionStyle: View {
    let role: IconRole
    let colors: PopupColors
    let store: Store
    @ViewState private var fill: NSColor
    @ViewState private var ink: NSColor?
    @ViewState private var symbol: String?

    init(role: IconRole, colors: PopupColors, store: Store) {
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
            Button("Preview popup") { store.previewPopup(role) }
        }
    }

    private func select(_ name: String?) {
        colors.setSymbol(name, for: role)
        symbol = name
        store.updateColors()
    }
}
