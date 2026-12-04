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
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let webView = BrowserStore.shared.webView
        guard isActive, webView.superview !== nsView else { return }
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

            guard !shift || key == "+" else { return super.performKeyEquivalent(with: event) }
            switch key {
            case "l": store.focusAddressBar()
            case "r": store.reloadOrStop()
            case "[": store.goBack()
            case "]": store.goForward()
            case "=", "+": store.zoom(by: 0.1)
            case "-": store.zoom(by: -0.1)
            case "0": store.resetZoom()
            case "w":
                guard store.isPoppedOut else { return super.performKeyEquivalent(with: event) }
                store.dock()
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
            case #selector(NSResponder.cancelOperation(_:)):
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
    @State private var isPinned = BrowserPanelController.shared.isPinned

    private var isPanel: Bool { host == .panel }

    var body: some View {
        HStack(spacing: 2) {
            BrowserIconButton(systemName: "chevron.left", help: "Back") { store.goBack() }
                .disabled(!store.canGoBack)
            BrowserIconButton(systemName: "chevron.right", help: "Forward") { store.goForward() }
                .disabled(!store.canGoForward)
            BrowserIconButton(
                systemName: store.isLoading ? "xmark" : "arrow.clockwise",
                help: store.isLoading ? "Stop" : "Reload"
            ) { store.reloadOrStop() }
                .disabled(!store.hasPage)

            addressBar
                .padding(.horizontal, 6)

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
                displayText: BrowserAddress.display(store.url),
                fullText: store.url?.absoluteString ?? "",
                isActiveHost: store.host == host,
                focusRequest: store.addressFocusRequest,
                isEditing: $isEditing,
                onSubmit: { store.load($0) }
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
    }

    private var addressIcon: String {
        if isEditing || store.url == nil { return "magnifyingglass" }
        return store.url?.scheme == "https" ? "lock.fill" : "lock.open.fill"
    }

    private var progressBar: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(.white.opacity(0.85))
                .frame(width: max(0, geometry.size.width * store.progress), height: 2)
                .animation(.easeOut(duration: 0.2), value: store.progress)
        }
        .frame(height: 2)
        .opacity(store.isLoading ? 1 : 0)
        .animation(.easeOut(duration: 0.3), value: store.isLoading)
        .allowsHitTesting(false)
    }
}

// MARK: - Content

struct BrowserContent: View {
    let host: BrowserStore.Host
    @ObservedObject private var store = BrowserStore.shared

    var body: some View {
        ZStack {
            if store.hasPage {
                BrowserWebContainer(
                    isActive: store.host == host,
                    cornerRadius: host == .notch ? 10 : 0
                )
                if let message = store.errorMessage {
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
