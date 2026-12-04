import AppKit
import SwiftUI

/// The popped-out browser: a resizable panel that floats above other windows.
///
/// It is a non-activating panel, so it can take keyboard focus without odinv2
/// ever becoming the active application. No Dock icon, no menu bar, no app
/// switcher entry: the process stays an agent app the whole time.
final class BrowserPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
            styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        // The toolbar draws its own controls; the system ones sit at a
        // different height and would not line up with it.
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = .black
        minSize = NSSize(width: 380, height: 260)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class BrowserPanelController {
    static let shared = BrowserPanelController()

    private static let frameName = "OdinBrowserPanel"
    private static let pinnedKey = "browser.panelPinned"

    private var panel: BrowserPanel?

    /// Whether the panel stays above every other window.
    var isPinned: Bool {
        get { UserDefaults.standard.object(forKey: Self.pinnedKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.pinnedKey)
            panel?.level = newValue ? .floating : .normal
        }
    }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.level = isPinned ? .floating : .normal
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> BrowserPanel {
        let panel = BrowserPanel()
        panel.contentView = NSHostingView(rootView: FloatingBrowserView())

        // Restore the last size and position; first time, centre it on the
        // screen the pointer is on.
        if !panel.setFrameUsingName(Self.frameName) {
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                let size = NSSize(
                    width: min(1000, visible.width - 120),
                    height: min(680, visible.height - 120)
                )
                panel.setFrame(
                    NSRect(
                        x: (visible.midX - size.width / 2).rounded(),
                        y: (visible.midY - size.height / 2).rounded(),
                        width: size.width,
                        height: size.height
                    ),
                    display: false
                )
            }
        }
        panel.setFrameAutosaveName(Self.frameName)
        return panel
    }
}

/// Root view of the floating panel.
struct FloatingBrowserView: View {
    @ObservedObject private var store = BrowserStore.shared

    var body: some View {
        VStack(spacing: 0) {
            BrowserToolbar(host: .panel)
                .zIndex(1)
            if store.tabs.count > 1 {
                BrowserTabStrip()
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
            BrowserContent(host: .panel)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}
