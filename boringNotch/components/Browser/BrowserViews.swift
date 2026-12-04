import AppKit
import SwiftUI
import WebKit

// MARK: - Web view

/// The notch is a panel that refuses key status until asked. A click on the
/// page has to claim it first, or typing into a web form goes nowhere.
final class BrowserWebView: WKWebView {
    override func mouseDown(with event: NSEvent) {
        claimKeyStatus(for: window)
        super.mouseDown(with: event)
    }
}

@MainActor
func claimKeyStatus(for window: NSWindow?) {
    (window as? BoringNotchWindow)?.enableKeyWindow()
    window?.makeKey()
}

/// Places the shared web view inside whichever host currently owns it.
struct BrowserWebContainer: NSViewRepresentable {
    /// Changes when ownership moves, which is what makes SwiftUI call update.
    let isActive: Bool
    /// Likewise for switching tabs.
    let tabID: UUID
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let webView = BrowserStore.shared.active.webView
        guard isActive, webView.superview !== nsView else { return }
        // Only the selected tab is on screen; the rest stay alive off-screen.
        nsView.subviews.forEach { $0.removeFromSuperview() }
        webView.removeFromSuperview()
        webView.frame = nsView.bounds
        webView.autoresizingMask = [.width, .height]
        nsView.addSubview(webView)
    }
}

// MARK: - Keyboard

/// odinv2 has no menu bar, so nothing dispatches the usual shortcuts. This
/// invisible view sits in the browser's hierarchy and handles them.
struct BrowserKeyCommands: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { CatcherView(frame: .zero) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class CatcherView: NSView {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard modifiers == .command || modifiers == [.command, .shift],
                  let key = event.charactersIgnoringModifiers?.lowercased()
            else { return super.performKeyEquivalent(with: event) }

            let store = BrowserStore.shared
            let shift = modifiers.contains(.shift)

            // Editing commands go to whatever has focus: the address bar's
            // field editor or the page.
            let editing: Selector? = switch (key, shift) {
            case ("c", false): #selector(NSText.copy(_:))
            case ("v", false): #selector(NSText.paste(_:))
            case ("x", false): #selector(NSText.cut(_:))
            case ("a", false): #selector(NSText.selectAll(_:))
            case ("z", false): Selector(("undo:"))
            case ("z", true): Selector(("redo:"))
            default: nil
            }
            if let editing {
                return NSApp.sendAction(editing, to: nil, from: self)
            }

            if shift {
                switch key {
                case "[", "{": store.selectAdjacent(-1)
                case "]", "}": store.selectAdjacent(1)
                case "=", "+": store.zoom(by: 0.1)
                default: return super.performKeyEquivalent(with: event)
                }
                return true
            }

            if let digit = Int(key), (1...9).contains(digit) {
                store.select(position: digit)
                return true
            }

            switch key {
            case "t": store.newTab()
            case "l": store.focusAddressBar()
            case "r": store.reloadOrStop()
            case "[": store.goBack()
            case "]": store.goForward()
            case "=": store.zoom(by: 0.1)
            case "-": store.zoom(by: -0.1)
            case "0": store.resetZoom()
            case "w": store.close(store.activeID)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
    }
}

// MARK: - Address field

struct BrowserAddressField: NSViewRepresentable {
    /// Shown while idle: the address without its scheme.
    let displayText: String
    /// Swapped in when editing starts, so the whole URL can be edited.
    let fullText: String
    /// Only the host that owns the page answers focus requests.
    let isActiveHost: Bool
    let focusRequest: Int
    @Binding var isEditing: Bool
    let onSubmit: (String) -> Void
    /// Fires as the user types, to drive suggestions.
    var onTextChange: (String) -> Void = { _ in }
    /// Up/down arrows. Return true if a suggestion list consumed the key.
    var onMove: (Int) -> Bool = { _ in false }
    /// Escape. Return true if it only dismissed suggestions.
    var onDismiss: () -> Bool = { false }

    final class Field: NSTextField {
        var onWillFocus: (() -> Void)?

        override func mouseDown(with event: NSEvent) {
            claimKeyStatus(for: window)
            super.mouseDown(with: event)
        }

        override func becomeFirstResponder() -> Bool {
            // The text must be swapped before the field editor attaches;
            // setting it afterwards aborts the edit.
            onWillFocus?()
            let accepted = super.becomeFirstResponder()
            if accepted {
                DispatchQueue.main.async { [weak self] in
                    self?.currentEditor()?.selectAll(nil)
                }
            }
            return accepted
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BrowserAddressField
        var lastFocusRequest: Int
        var editing = false

        init(_ parent: BrowserAddressField) {
            self.parent = parent
            lastFocusRequest = parent.focusRequest
        }

        func willFocus(_ field: NSTextField) {
            editing = true
            field.stringValue = parent.fullText
            DispatchQueue.main.async { self.parent.isEditing = true }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.onTextChange(field.stringValue)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            editing = false
            (notification.object as? NSTextField)?.stringValue = parent.displayText
            DispatchQueue.main.async { self.parent.isEditing = false }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                let text = textView.string
                control.window?.makeFirstResponder(nil)
                parent.onSubmit(text)
                return true
            case #selector(NSResponder.moveDown(_:)):
                return parent.onMove(1)
            case #selector(NSResponder.moveUp(_:)):
                return parent.onMove(-1)
            case #selector(NSResponder.cancelOperation(_:)):
                // First Escape closes the suggestions, the second leaves the field.
                if parent.onDismiss() { return true }
                control.abortEditing()
                control.window?.makeFirstResponder(nil)
                controlDidAbort(control)
                return true
            default:
                return false
            }
        }

        /// abortEditing skips the end-editing notification.
        private func controlDidAbort(_ control: NSControl) {
            editing = false
            control.stringValue = parent.displayText
            DispatchQueue.main.async { self.parent.isEditing = false }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12)
        field.textColor = .white
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.placeholderAttributedString = NSAttributedString(
            string: "Search or enter address",
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.35),
                .font: NSFont.systemFont(ofSize: 12),
            ]
        )
        field.stringValue = displayText
        field.onWillFocus = { [weak field, weak coordinator = context.coordinator] in
            guard let field else { return }
            coordinator?.willFocus(field)
        }
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        if !coordinator.editing, field.stringValue != displayText {
            field.stringValue = displayText
        }

        if focusRequest != coordinator.lastFocusRequest {
            coordinator.lastFocusRequest = focusRequest
            guard isActiveHost else { return }
            DispatchQueue.main.async {
                claimKeyStatus(for: field.window)
                field.window?.makeFirstResponder(field)
            }
        }
    }
}

// MARK: - Toolbar

struct BrowserIconButton: View {
    let systemName: String
    let help: String
    var isOn = false
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(isEnabled ? (isOn || isHovering ? 1 : 0.7) : 0.22))
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(.white.opacity(isEnabled && (isHovering || isOn) ? 0.12 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(help)
    }
}

struct BrowserToolbar: View {
    let host: BrowserStore.Host
    /// Called after the page has left for the floating panel.
    var onPopOut: () -> Void = {}

    @ObservedObject private var store = BrowserStore.shared
    @State private var isEditing = false
    @StateObject private var suggestions = BrowserSuggestionModel()
    @State private var isPinned = BrowserPanelController.shared.isPinned

    private var isPanel: Bool { host == .panel }
    private var tab: BrowserTab { store.active }

    var body: some View {
        HStack(spacing: 2) {
            BrowserIconButton(systemName: "chevron.left", help: "Back") { store.goBack() }
                .disabled(!tab.canGoBack)
            BrowserIconButton(systemName: "chevron.right", help: "Forward") { store.goForward() }
                .disabled(!tab.canGoForward)
            BrowserIconButton(
                systemName: tab.isLoading ? "xmark" : "arrow.clockwise",
                help: tab.isLoading ? "Stop" : "Reload"
            ) { store.reloadOrStop() }
                .disabled(!tab.hasPage)

            addressBar
                .padding(.horizontal, 6)

            BrowserIconButton(systemName: "plus", help: "New tab") { store.newTab() }

            if isPanel {
                BrowserIconButton(
                    systemName: isPinned ? "pin.fill" : "pin",
                    help: isPinned ? "Stop keeping on top" : "Keep on top",
                    isOn: isPinned
                ) {
                    isPinned.toggle()
                    BrowserPanelController.shared.isPinned = isPinned
                }
                BrowserIconButton(systemName: "pip.enter", help: "Return to notch") { store.dock() }
            } else {
                BrowserIconButton(systemName: "pip.exit", help: "Pop out into a floating window") {
                    store.popOut()
                    onPopOut()
                }
            }
        }
        .padding(.horizontal, isPanel ? 10 : 0)
        .frame(height: isPanel ? 44 : 36)
        .overlay(alignment: .bottom) { progressBar }
        .background(BrowserKeyCommands().frame(width: 0, height: 0))
    }

    private var addressBar: some View {
        HStack(spacing: 6) {
            Image(systemName: addressIcon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 12)

            BrowserAddressField(
                displayText: BrowserAddress.display(tab.url),
                fullText: tab.url?.absoluteString ?? "",
                isActiveHost: store.host == host,
                focusRequest: store.addressFocusRequest,
                isEditing: $isEditing,
                onSubmit: { text in
                    // A highlighted suggestion wins over the typed text.
                    let target = suggestions.selected?.target ?? text
                    suggestions.clear()
                    store.load(target)
                },
                onTextChange: { suggestions.update(for: $0) },
                onMove: { offset in
                    guard !suggestions.items.isEmpty else { return false }
                    suggestions.move(offset)
                    return true
                },
                onDismiss: {
                    guard !suggestions.items.isEmpty else { return false }
                    suggestions.clear()
                    return true
                }
            )
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.white.opacity(isEditing ? 0.14 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(isEditing ? 0.28 : 0), lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.15), value: isEditing)
        // Drawn inline rather than as a popover: a popover is its own window,
        // which would take focus from the notch and collapse it.
        .overlay(alignment: .top) {
            if isEditing && !suggestions.items.isEmpty {
                BrowserSuggestionList(model: suggestions) { item in
                    suggestions.clear()
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    store.load(item.target)
                }
                .fixedSize(horizontal: false, vertical: true)
                .offset(y: 34)
                .transition(.opacity)
            }
        }
        .onChange(of: isEditing) { _, editing in
            guard !editing else { return }
            // Delayed so a click on a row lands before the list goes away.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if !isEditing { suggestions.clear() }
            }
        }
    }

    private var addressIcon: String {
        if isEditing || tab.url == nil { return "magnifyingglass" }
        return tab.url?.scheme == "https" ? "lock.fill" : "lock.open.fill"
    }

    private var progressBar: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(.white.opacity(0.85))
                .frame(width: max(0, geometry.size.width * tab.progress), height: 2)
                .animation(.easeOut(duration: 0.2), value: tab.progress)
        }
        .frame(height: 2)
        .opacity(tab.isLoading ? 1 : 0)
        .animation(.easeOut(duration: 0.3), value: tab.isLoading)
        .allowsHitTesting(false)
    }
}

// MARK: - Tab strip

/// Shown once there is more than one tab; a single page needs no strip.
struct BrowserTabStrip: View {
    @ObservedObject private var store = BrowserStore.shared

    var body: some View {
        HStack(spacing: 4) {
            ForEach(store.tabs) { tab in
                BrowserTabPill(
                    title: tab.displayTitle,
                    isLoading: tab.isLoading,
                    isSelected: tab.id == store.activeID,
                    onSelect: { store.select(tab.id) },
                    onClose: { store.close(tab.id) }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 26)
        .animation(.easeOut(duration: 0.18), value: store.tabs.map(\.id))
    }
}

struct BrowserTabPill: View {
    let title: String
    let isLoading: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                if isHovering || isSelected {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Close tab")
                } else if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                }
            }
            .frame(width: 16, height: 16)

            Text(title)
                .font(.system(size: 11, weight: isSelected ? .medium : .regular))
                .foregroundStyle(.white.opacity(isSelected ? 0.95 : 0.55))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .frame(maxWidth: 220, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.14 : (isHovering ? 0.08 : 0.04)))
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }
}

// MARK: - Content

struct BrowserContent: View {
    let host: BrowserStore.Host
    @ObservedObject private var store = BrowserStore.shared

    var body: some View {
        ZStack {
            if store.active.hasPage {
                BrowserWebContainer(
                    isActive: store.host == host,
                    tabID: store.activeID,
                    cornerRadius: host == .notch ? 10 : 0
                )
                if let message = store.active.errorMessage {
                    errorState(message)
                }
            } else {
                startPage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var startPage: some View {
        VStack(spacing: 8) {
            Image(systemName: "globe")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.white.opacity(0.55))
            Text("Search or enter a website")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
            Text("Command L focuses the address bar")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { store.focusAddressBar() }
        // Only shown for the instant before a new tab's home page starts.
        .onAppear { store.active.loadHomeIfBlank() }
        .onChange(of: store.activeID) { _, _ in store.active.loadHomeIfBlank() }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.white.opacity(0.55))
            Text("This page didn't load")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("Try again") { store.reloadOrStop() }
                .buttonStyle(BrowserPillButtonStyle())
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}

struct BrowserPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 26)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.22 : 0.12)))
    }
}
