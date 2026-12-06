import SwiftUI
import WebKit

/// Loads an arbitrary URL (Anki web, Duolingo, your own page). Unlocks after a timer, or, with
/// `unlock: page` on a bridged pack, when the page says so.
/// Shares the default cookie store so logins on those sites persist.
struct WebInterruptView: View {
    let url: URL
    let unlockAfterSeconds: Int
    let hideSelectors: [String]
    let bridged: Bool               // page owns swipes; talks to the app via ScrollGate.*
    let pageUnlocks: Bool           // unlock rule `page`: no timer, page posts complete
    let unlocked: Bool              // card's unlock rule met (mirrored to the page)
    let onComplete: (InterruptResult) -> Void
    let onPage: (PageEvent) -> Void

    @State private var remaining: Int

    init(url: URL, unlockAfterSeconds: Int, hideSelectors: [String] = [], bridged: Bool = false,
         pageUnlocks: Bool = false, unlocked: Bool = false,
         onComplete: @escaping (InterruptResult) -> Void, onPage: @escaping (PageEvent) -> Void = { _ in }) {
        self.url = url
        self.unlockAfterSeconds = unlockAfterSeconds
        self.hideSelectors = hideSelectors
        self.bridged = bridged
        self.pageUnlocks = pageUnlocks
        self.unlocked = unlocked
        self.onComplete = onComplete
        self.onPage = onPage
        _remaining = State(initialValue: pageUnlocks ? 0 : unlockAfterSeconds)
    }

    private var web: some View {
        PlainWebView(url: url, hideSelectors: hideSelectors, bridged: bridged, unlocked: unlocked,
                     onPage: onPage, onPageComplete: pageUnlocks ? onComplete : nil)
    }

    private var countdown: some View {
        Text("Unlocks in \(remaining)s")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
    }

    var body: some View {
        Group {
            if bridged {
                // Full-bleed page; countdown floats so it doesn't take page height.
                web.ignoresSafeArea()
                    .overlay(alignment: .top) {
                        if remaining > 0 {
                            countdown.padding(.horizontal, 12)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(.top, 54)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                VStack(spacing: 0) {
                    web
                    if remaining > 0 { countdown }
                }
            }
        }
        .task {
            guard !pageUnlocks else { return }
            while remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                remaining -= 1
            }
            onComplete(.done)
        }
    }
}

struct PlainWebView: UIViewRepresentable {
    let url: URL
    var hideSelectors: [String] = []
    var bridged = false
    var unlocked = false
    var onPage: (PageEvent) -> Void = { _ in }
    var onPageComplete: ((InterruptResult) -> Void)? = nil   // nil: page can't unlock the card

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.websiteDataStore = WKWebsiteDataStore.default()
        if !hideSelectors.isEmpty,
           let data = try? JSONEncoder().encode(hideSelectors),
           let json = String(data: data, encoding: .utf8) {
            // Per-pack hide list (manifest.hideSelectors)
            let js = """
            (function(){var s=document.createElement('style');
            s.textContent=\(json).join(',')+'{display:none !important}';
            (document.head||document.documentElement).appendChild(s);})();
            """
            cfg.userContentController.addUserScript(
                WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if bridged {
            let bridge = PageBridge(allowedURL: url)
            context.coordinator.bridge = bridge
            cfg.userContentController.add(bridge, name: PageBridge.handlerName)
            cfg.userContentController.addUserScript(
                WKUserScript(source: PageBridge.pageAPI, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let web = WKWebView(frame: .zero, configuration: cfg)
        if bridged {
            // Page is the whole card: no rubber-banding (it would fight the edge hand-off), and
            // full-bleed so the page can use env(safe-area-inset-*).
            web.scrollView.bounces = false
            web.scrollView.contentInsetAdjustmentBehavior = .never
            web.navigationDelegate = context.coordinator
        }
        if #available(iOS 16.4, *) { web.isInspectable = true }
        context.coordinator.update(self)
        if url.isFileURL {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            web.load(URLRequest(url: url))
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.update(self)
        context.coordinator.sendState(to: uiView)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        if coordinator.bridge != nil {
            uiView.configuration.userContentController.removeScriptMessageHandler(forName: PageBridge.handlerName)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var bridge: PageBridge?
        private var unlocked = false
        private var sentUnlocked: Bool?

        /// SwiftUI rebuilds the struct; keep the bridge pointed at the current closures.
        func update(_ view: PlainWebView) {
            unlocked = view.unlocked
            bridge?.onEvent = view.onPage
            bridge?.onComplete = view.onPageComplete
        }

        func sendState(to web: WKWebView) {
            guard bridge != nil, sentUnlocked != unlocked else { return }
            sentUnlocked = unlocked
            web.evaluateJavaScript(PageBridge.setStateJS(unlocked: unlocked), completionHandler: nil)
        }

        // JS state resets per load: resend.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            sentUnlocked = nil
            sendState(to: webView)
        }
    }
}
