import SwiftUI

/// The Browser tab. Shows the shared page inline, or a placeholder while the
/// page is living in the floating panel.
struct NotchBrowserView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var store = BrowserStore.shared
    @State private var hostWindow: NSWindow?

    var body: some View {
        VStack(spacing: 8) {
            if store.isPoppedOut {
                poppedOutState
            } else {
                BrowserToolbar(host: .notch) {
                    // The page now lives in the panel; get the notch out of its way.
                    vm.close()
                }
                .zIndex(1)
                if store.tabs.count > 1 {
                    BrowserTabStrip()
                }
                BrowserContent(host: .notch)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Same reason as chat: the panel only takes focus once asked.
        .simultaneousGesture(TapGesture().onEnded { claimKeyStatus(for: hostWindow) })
        .background(WindowAccessor(window: $hostWindow))
        .onAppear {
            guard !store.active.hasPage, !store.isPoppedOut else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                store.focusAddressBar()
            }
        }
        .onDisappear {
            (hostWindow as? BoringNotchWindow)?.disableKeyWindow()
        }
    }

    private var poppedOutState: some View {
        VStack(spacing: 8) {
            Image(systemName: "pip")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.white.opacity(0.55))
            Text("Browser is in a floating window")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
            if store.active.hasPage {
                Text(store.tabs.count > 1 ? "\(store.tabs.count) tabs" : store.active.displayTitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .frame(maxWidth: 360)
            }
            HStack(spacing: 8) {
                Button("Show window") {
                    BrowserPanelController.shared.show()
                    vm.close()
                }
                Button("Return to notch") { store.dock() }
            }
            .buttonStyle(BrowserPillButtonStyle())
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
