import SwiftUI
import UIKit
import WebKit

// Cue's web app, from your server. Everything you see and play is the web
// app itself; this adds what a browser tab lacks: it keeps the server's
// address, turns the phone for films, opens other sites and apps outside,
// saves downloads, and has a page for when the server can't be reached.

struct CueProblem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
final class WebApp: NSObject, ObservableObject {
    enum Stage: Equatable { case server, loading, ready, unavailable(String) }

    @Published private(set) var stage: Stage = .loading
    @Published private(set) var server: String
    // A film, an episode or a full-screen channel is open.
    @Published private(set) var watching = false

    private let defaults = UserDefaults.standard
    private var started = false
    private var address: NSKeyValueObservation?
    private var saved: [WKDownload: URL] = [:]

    override init() {
        server = UserDefaults.standard.string(forKey: "server") ?? ""
        super.init()
    }

    private(set) lazy var view: WKWebView = {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        // As Safari names itself, so Cue picks the streams it picks there.
        config.applicationNameForUserAgent = "Version/\(UIDevice.current.systemVersion) Mobile/15E148 Safari/604.1 CueiPhone/2"
        config.userContentController.add(MessageRelay(self), name: "cue")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = false
        view.isOpaque = false
        view.backgroundColor = UIColor(Color.cueBackground)
        view.scrollView.backgroundColor = UIColor(Color.cueBackground)
        view.underPageBackgroundColor = UIColor(Color.cueBackground)
        view.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        view.isInspectable = true
        #endif
        // The web app moves between its pages without loading, so follow
        // the address rather than page loads.
        address = view.observe(\.url) { [weak self] _, _ in
            Task { @MainActor in self?.moved() }
        }
        return view
    }()

    // ---- The server ----

    func start() {
        guard !started else { return }
        started = true
        if server.isEmpty { stage = .server } else { load() }
    }

    func changeServer() {
        view.stopLoading()
        stage = .server
    }

    // Checks the address really is a Cue, then opens it.
    func useServer(_ typed: String) async throws {
        let base = Self.tidy(typed)
        guard !base.isEmpty, let url = URL(string: base + "/api/onboarding/status") else {
            throw CueProblem("Type your server’s address first.")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8))
        } catch {
            throw CueProblem("Couldn’t reach \(base). Check the address and that the server is on. (\(error.localizedDescription))")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, String(decoding: data, as: UTF8.self).contains("firstRunNeeded") else {
            throw CueProblem("That address answered, but it isn’t Cue (status \(status)).")
        }
        server = base
        defaults.set(base, forKey: "server")
        load()
    }

    // What people type, as a base address, the same way as Cue on Apple TV
    // (Cue.tidy) and Fire TV: a domain is https; an IP address or a name at
    // home is http with Cue's port, 8264, unless one is given.
    static func tidy(_ typed: String) -> String {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        let lower = s.lowercased()
        if s.isEmpty || lower.hasPrefix("http://") || lower.hasPrefix("https://") { return s }
        let hostPart = String(s.prefix { $0 != "/" })
        let host = (hostPart.split(separator: ":").first.map(String.init) ?? hostPart).lowercased()
        let ip = host.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil
        let home = ip || !host.contains(".") || [".local", ".lan", ".home"].contains { host.hasSuffix($0) }
        if !home { return "https://" + s }
        if hostPart.contains(":") { return "http://" + s }
        return "http://" + hostPart + ":8264" + s.dropFirst(hostPart.count)
    }

    // ---- Loading ----

    func load() {
        // The CI screenshots open a chosen page (launched with -page /watch/live).
        let page = defaults.string(forKey: "page") ?? "/watch"
        guard let url = URL(string: server + page) else { stage = .server; return }
        stage = .loading
        Task {
            await prepare()
            view.load(URLRequest(url: url, timeoutInterval: 20))
        }
    }

    // The page's script, and once, the sign-in and profile kept by the
    // earlier versions of this app, so updating doesn't sign anyone out.
    private func prepare() async {
        let scripts = view.configuration.userContentController
        scripts.removeAllUserScripts()
        if let file = Bundle.main.url(forResource: "page", withExtension: "js"),
           let source = try? String(contentsOf: file, encoding: .utf8) {
            scripts.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        } else {
            assertionFailure("page.js is missing from the app")
        }
        guard let token = defaults.string(forKey: "profileToken"), !token.isEmpty, let base = URL(string: server) else { return }
        for cookie in HTTPCookieStorage.shared.cookies(for: base) ?? [] {
            await view.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        }
        // Written as JSON, so nothing in them can end the string early.
        guard let data = try? JSONEncoder().encode([token, base.host ?? ""]) else { return }
        let source = """
        (() => { const [token, host] = \(String(decoding: data, as: UTF8.self))
          if (location.hostname === host && !localStorage.getItem('cue-profile')) localStorage.setItem('cue-profile', token) })()
        """
        scripts.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    private func forgetOldProfile() {
        guard defaults.string(forKey: "profileToken") != nil else { return }
        defaults.removeObject(forKey: "profileToken")
        Task { await prepare() }
    }

    private func failed(_ error: Error) {
        let e = error as NSError
        // Replaced by another load, or handed to another app or a download.
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        stage = .unavailable(error.localizedDescription)
    }

    // ---- Films sideways ----

    private func moved() {
        guard let url = view.url else { return }
        let path = url.path
        let full = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "full" && $0.value == "1" } == true
        let now = path.hasPrefix("/watch/play/") || path.hasPrefix("/watch/recording/") || path.hasPrefix("/watch/live/play/")
            || (path == "/watch/live" && full)
        guard now != watching else { return }
        watching = now
        // Dragging along the time bar mustn't leave the player.
        view.allowsBackForwardNavigationGestures = !now
        Orientation.allow(now ? .allButUpsideDown : .portrait, turnTo: now ? .landscape : .portrait)
    }

    fileprivate func received(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, isServer(message.frameInfo.request.url ?? view.url),
              let body = message.body as? [String: String] else { return }
        if body["changeServer"] != nil { changeServer() }
        if let turn = body["turn"], watching {
            Orientation.allow(.allButUpsideDown, turnTo: turn == "landscape" ? .landscape : .portrait)
        }
    }

    private func isServer(_ url: URL?) -> Bool {
        guard let url, let base = URL(string: server) else { return false }
        return url.host?.lowercased() == base.host?.lowercased() && url.port == base.port
    }

    private var top: UIViewController? {
        var c = view.window?.rootViewController
        while let next = c?.presentedViewController { c = next }
        return c
    }
}

// The web view keeps its message handler for good; this keeps it from
// keeping the app's object too.
private final class MessageRelay: NSObject, WKScriptMessageHandler {
    weak var web: WebApp?
    init(_ web: WebApp) { self.web = web }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        web?.received(message)
    }
}

struct WebPage: UIViewRepresentable {
    let web: WebApp
    func makeUIView(context: Context) -> WKWebView { web.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

extension WebApp: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return decisionHandler(.cancel) }
        let web = ["http", "https"].contains(scheme)
        if action.shouldPerformDownload, isServer(url) || scheme == "blob" { return decisionHandler(.download) }
        // Frames inside a page (trailers), and pages the web app makes itself.
        if action.targetFrame?.isMainFrame == false || ["about", "blob", "data"].contains(scheme) { return decisionHandler(.allow) }
        // Infuse, VLC, mail; and links to other sites, which open in Safari.
        if !web || (action.navigationType == .linkActivated && !isServer(url)) {
            UIApplication.shared.open(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        let status = (response.response as? HTTPURLResponse)?.statusCode ?? 200
        if response.isForMainFrame, status >= 500 {
            stage = .unavailable("The server answered with an error (\(status)).")
            return decisionHandler(.cancel)
        }
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        stage = .ready // Cue's own opening animation takes over from here
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if isServer(webView.url) { forgetOldProfile() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    // iOS frees a page's memory when the phone runs short: open it again
    // where it was, not on a blank screen.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView.url == nil { load() } else { webView.reload() }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
}

extension WebApp: WKUIDelegate {
    // Links that open a new tab: Cue's own open here, others in Safari.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if isServer(url) { webView.load(action.request) } else { UIApplication.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        guard let top else { return completionHandler() }
        top.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        guard let top else { return completionHandler(false) }
        top.present(alert, animated: true)
    }
}

// Downloads (a backup, a calendar file) end in the share sheet.
extension WebApp: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent((suggestedFilename as NSString).lastPathComponent)
        saved[download] = file
        completionHandler(file)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = saved.removeValue(forKey: download) else { return }
        top?.present(UIActivityViewController(activityItems: [file], applicationActivities: nil), animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        saved[download] = nil
    }
}

// ---- Turning the phone ----

@MainActor
enum Orientation {
    static var mask: UIInterfaceOrientationMask = .portrait

    static func allow(_ allowed: UIInterfaceOrientationMask, turnTo: UIInterfaceOrientationMask) {
        mask = allowed
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: turnTo)) { _ in }
        }
    }
}

final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Orientation.mask
    }
}
