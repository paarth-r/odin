import AppKit
import Combine
import WebKit

/// Turns whatever was typed in the address bar into something loadable.
enum BrowserAddress {
    static let searchTemplate = "https://www.google.com/search?q="
    /// What a new tab opens to.
    static let home = "https://www.google.com/"

    static func resolve(_ raw: String) -> URL? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        if let url = URL(string: input), let scheme = url.scheme?.lowercased(),
           ["http", "https", "file", "about"].contains(scheme) {
            return url
        }

        if looksLikeHost(input) {
            let host = input.split(separator: "/").first.map(String.init) ?? input
            let bare = host.split(separator: ":").first.map(String.init) ?? host
            // Local and numeric hosts rarely have certificates.
            let scheme = (bare == "localhost" || bare.hasSuffix(".local") || isIPv4(bare)) ? "http" : "https"
            if let url = URL(string: "\(scheme)://\(input)") { return url }
        }

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let query = input.addingPercentEncoding(withAllowedCharacters: allowed) ?? input
        return URL(string: searchTemplate + query)
    }

    /// The address as shown when the field is not being edited.
    static func display(_ url: URL?) -> String {
        guard let url else { return "" }
        var text = url.absoluteString
        for prefix in ["https://www.", "http://www.", "https://", "http://"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            break
        }
        if text.hasSuffix("/") { text.removeLast() }
        return text
    }

    private static func looksLikeHost(_ input: String) -> Bool {
        guard !input.contains(" ") else { return false }
        let host = input.split(separator: "/").first.map(String.init) ?? input
        let bare = host.split(separator: ":").first.map(String.init) ?? host
        if bare == "localhost" || isIPv4(bare) { return true }
        let parts = bare.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        // "3.14" is a number, not a site.
        guard let tld = parts.last, tld.count >= 2, tld.allSatisfy({ $0.isLetter }) else { return false }
        return true
    }

    private static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }
}

/// One page: a web view plus the state the toolbar and tab strip show for it.
@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    let webView: BrowserWebView

    @Published private(set) var url: URL?
    @Published private(set) var title: String = ""
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var errorMessage: String?
    /// False until the first navigation, so a new tab shows the start page.
    @Published private(set) var hasPage = false

    private var observations: [NSKeyValueObservation] = []

    /// What the tab strip shows.
    var displayTitle: String {
        if !title.isEmpty { return title }
        if let host = url?.host { return host }
        return "New Tab"
    }

    /// `configuration` is supplied by WebKit when a page opens a new window,
    /// and must be used as given for the opener relationship to work.
    init(configuration: WKWebViewConfiguration? = nil, uiDelegate: WKUIDelegate) {
        let configuration = configuration ?? Self.makeConfiguration()
        webView = BrowserWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = uiDelegate
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        #if DEBUG
        webView.isInspectable = true
        #endif

        observations = [
            webView.observe(\.url) { [weak self] view, _ in
                Task { @MainActor in self?.url = view.url }
            },
            webView.observe(\.title) { [weak self] view, _ in
                Task { @MainActor in self?.title = view.title ?? "" }
            },
            webView.observe(\.isLoading) { [weak self] view, _ in
                Task { @MainActor in self?.isLoading = view.isLoading }
            },
            webView.observe(\.estimatedProgress) { [weak self] view, _ in
                Task { @MainActor in self?.progress = view.estimatedProgress }
            },
            webView.observe(\.canGoBack) { [weak self] view, _ in
                Task { @MainActor in self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] view, _ in
                Task { @MainActor in self?.canGoForward = view.canGoForward }
            },
        ]
    }

    private static func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        // The persistent store keeps cookies and site data on disk, shared by
        // every tab, so logins survive closing a tab or relaunching the app.
        configuration.websiteDataStore = .default()
        // Sites sniff the user agent; without a Safari token many serve a
        // degraded or "unsupported browser" page.
        configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        return configuration
    }

    func load(_ input: String) {
        guard let url = BrowserAddress.resolve(input) else { return }
        errorMessage = nil
        hasPage = true
        webView.load(URLRequest(url: url))
    }

    /// Loads the home page into a tab that has not been anywhere yet. Called
    /// when the tab first comes on screen rather than when it is created, so
    /// launching the app does not hit the network for a browser nobody opened.
    func loadHomeIfBlank() {
        guard !hasPage else { return }
        load(BrowserAddress.home)
    }

    /// Still sitting on the home page it opened to.
    var isFresh: Bool {
        !hasPage || (!canGoBack && webView.url?.absoluteString == BrowserAddress.home)
    }

    /// A tab WebKit opened for a page starts loading on its own.
    func markOpenedByPage() { hasPage = true }

    func goBack() { errorMessage = nil; webView.goBack() }
    func goForward() { errorMessage = nil; webView.goForward() }

    func reloadOrStop() {
        if isLoading {
            webView.stopLoading()
        } else {
            errorMessage = nil
            webView.reload()
        }
    }

    func zoom(by step: Double) {
        webView.pageZoom = min(3, max(0.5, webView.pageZoom + step))
    }

    func resetZoom() { webView.pageZoom = 1 }
}

extension BrowserTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        errorMessage = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url {
            BrowserHistory.shared.record(url: url, title: webView.title ?? "")
        }
    }

    private func report(_ error: Error) {
        let nsError = error as NSError
        // Cancelled loads (stop button, a redirect superseding a request) are
        // not failures worth showing.
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        // 102 = "frame load interrupted", raised when a link turns into a download.
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        errorMessage = nsError.localizedDescription
    }
}

/// One browser for the whole app. Its tabs' web views are handed between the
/// notch tab and the floating panel, so popping out keeps every page, its
/// scroll position and its session exactly as they were.
@MainActor
final class BrowserStore: NSObject, ObservableObject {
    static let shared = BrowserStore()

    enum Host { case notch, panel }

    @Published private(set) var tabs: [BrowserTab] = []
    @Published private(set) var activeID = UUID()
    @Published private(set) var isPoppedOut = false
    /// Bumped to ask the visible address bar to take focus.
    @Published private(set) var addressFocusRequest = 0

    var host: Host { isPoppedOut ? .panel : .notch }

    /// The selected tab. There is always at least one.
    var active: BrowserTab {
        tabs.first { $0.id == activeID } ?? tabs[0]
    }

    private var tabObservers: [UUID: AnyCancellable] = [:]

    private override init() {
        super.init()
        let tab = BrowserTab(uiDelegate: self)
        adopt(tab, at: 0)
        activeID = tab.id
    }

    // MARK: Tabs

    /// Opens a tab next to the current one and selects it.
    @discardableResult
    func newTab(loading input: String? = nil) -> BrowserTab {
        let tab = BrowserTab(uiDelegate: self)
        insertAfterActive(tab)
        if let input {
            tab.load(input)
        } else {
            focusAddressBar()
        }
        return tab
    }

    func select(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeID = id
    }

    /// Cmd-1 through Cmd-8 pick by position; Cmd-9 is always the last tab.
    func select(position: Int) {
        guard !tabs.isEmpty else { return }
        let index = position >= 9 ? tabs.count - 1 : position - 1
        guard tabs.indices.contains(index) else { return }
        activeID = tabs[index].id
    }

    func selectAdjacent(_ offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        activeID = tabs[(index + offset + tabs.count) % tabs.count].id
    }

    func close(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }

        if tabs.count == 1 {
            // Closing the last tab leaves a fresh one on the home page; closing
            // that from the floating window sends the browser back to the notch.
            if tabs[0].isFresh {
                if isPoppedOut { dock() }
                return
            }
            let blank = BrowserTab(uiDelegate: self)
            adopt(blank, at: 1)
            activeID = blank.id
        } else if id == activeID {
            activeID = tabs[index == tabs.count - 1 ? index - 1 : index + 1].id
        }

        let closed = tabs.remove(at: index)
        tabObservers[closed.id] = nil
        closed.webView.stopLoading()
        closed.webView.removeFromSuperview()
    }

    private func insertAfterActive(_ tab: BrowserTab) {
        let index = (tabs.firstIndex { $0.id == activeID } ?? tabs.count - 1) + 1
        adopt(tab, at: index)
        activeID = tab.id
    }

    private func adopt(_ tab: BrowserTab, at index: Int) {
        // Re-publish tab changes so views observing the store stay current.
        tabObservers[tab.id] = tab.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        tabs.insert(tab, at: min(index, tabs.count))
    }

    // MARK: Navigation (active tab)

    func load(_ input: String) { active.load(input) }
    func goBack() { active.goBack() }
    func goForward() { active.goForward() }
    func reloadOrStop() { active.reloadOrStop() }
    func zoom(by step: Double) { active.zoom(by: step) }
    func resetZoom() { active.resetZoom() }

    func focusAddressBar() { addressFocusRequest += 1 }

    // MARK: Pop out

    func popOut() {
        guard !isPoppedOut else { return }
        detachWebViews()
        isPoppedOut = true
        BrowserPanelController.shared.show()
    }

    /// Sends the browser back to the notch tab and hides the floating panel.
    func dock() {
        guard isPoppedOut else { return }
        detachWebViews()
        isPoppedOut = false
        BrowserPanelController.shared.hide()
        BoringViewCoordinator.shared.currentView = .browser
    }

    /// A view can only live in one window, so the old host lets go first.
    private func detachWebViews() {
        tabs.forEach { $0.webView.removeFromSuperview() }
    }
}

// MARK: - WKUIDelegate

extension BrowserStore: WKUIDelegate {
    /// Links that ask for a new window open in a new tab.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let tab = BrowserTab(configuration: configuration, uiDelegate: self)
        tab.markOpenedByPage()
        insertAfterActive(tab)
        return tab.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tabs.first(where: { $0.webView === webView }) { close(tab.id) }
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.begin { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }
}
