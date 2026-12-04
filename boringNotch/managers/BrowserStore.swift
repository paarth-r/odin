import AppKit
import Combine
import WebKit

/// Turns whatever was typed in the address bar into something loadable.
enum BrowserAddress {
    static let searchTemplate = "https://www.google.com/search?q="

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

/// One browser for the whole app. The same web view is handed between the
/// notch tab and the floating panel, so popping out keeps the page, its scroll
/// position and its session exactly as they were.
@MainActor
final class BrowserStore: NSObject, ObservableObject {
    static let shared = BrowserStore()

    enum Host { case notch, panel }

    let webView: BrowserWebView

    @Published private(set) var url: URL?
    @Published private(set) var title: String = ""
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var errorMessage: String?
    /// False until the first navigation, so both hosts can show a start page.
    @Published private(set) var hasPage = false
    @Published private(set) var isPoppedOut = false
    /// Bumped to ask the visible address bar to take focus.
    @Published private(set) var addressFocusRequest = 0

    var host: Host { isPoppedOut ? .panel : .notch }

    private var observations: [NSKeyValueObservation] = []

    private override init() {
        let configuration = WKWebViewConfiguration()
        // Sites sniff the user agent; without a Safari token many serve a
        // degraded or "unsupported browser" page.
        configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        webView = BrowserWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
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

    // MARK: Navigation

    func load(_ input: String) {
        guard let url = BrowserAddress.resolve(input) else { return }
        errorMessage = nil
        hasPage = true
        webView.load(URLRequest(url: url))
    }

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

    func focusAddressBar() { addressFocusRequest += 1 }

    // MARK: Pop out

    func popOut() {
        guard !isPoppedOut else { return }
        webView.removeFromSuperview()
        isPoppedOut = true
        BrowserPanelController.shared.show()
    }

    /// Sends the page back to the notch tab and hides the floating panel.
    func dock() {
        guard isPoppedOut else { return }
        webView.removeFromSuperview()
        isPoppedOut = false
        BrowserPanelController.shared.hide()
        BoringViewCoordinator.shared.currentView = .browser
    }
}

// MARK: - WKNavigationDelegate

extension BrowserStore: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        errorMessage = nil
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

// MARK: - WKUIDelegate

extension BrowserStore: WKUIDelegate {
    /// There are no tabs, so links that ask for a new window open in place.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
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
