import Foundation
import WebKit

/// Message channel for a bridged `web` card. The page calls `ScrollGate.*` (see pageAPI);
/// messages arrive here as window.webkit.messageHandlers.scrollgate. Only the card's own page
/// (same origin as the item URL, main frame) is heard: links can lead anywhere.
final class PageBridge: NSObject, WKScriptMessageHandler {
    static let handlerName = "scrollgate"

    private let allowedURL: URL
    var onEvent: ((PageEvent) -> Void)?
    var onComplete: ((InterruptResult) -> Void)?

    init(allowedURL: URL) {
        self.allowedURL = allowedURL
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName,
              message.frameInfo.isMainFrame,
              Self.sameOrigin(message.frameInfo.securityOrigin, allowedURL),
              let body = message.body as? [String: Any],
              let type = body["type"] as? String,
              let parsed = Self.parse(type: type, body: body) else { return }
        switch parsed {
        case .event(let e): onEvent?(e)
        case .complete(let r): onComplete?(r)
        }
    }

    enum Message: Equatable {
        case event(PageEvent)
        case complete(InterruptResult)
    }

    /// Pure parse so it can be unit-tested. Unknown or malformed messages → nil.
    static func parse(type: String, body: [String: Any]) -> Message? {
        func num(_ k: String) -> Double? {
            guard let v = (body[k] as? NSNumber)?.doubleValue, v.isFinite else { return nil }
            return v
        }
        switch type {
        case "state":
            guard let i = num("index"), let c = num("count") else { return nil }
            return .event(.state(index: Int(i), count: Int(c)))
        case "edgeDrag":
            guard let dy = num("dy") else { return nil }
            return .event(.edgeDrag(dy: dy))
        case "edgeRelease":
            guard let dy = num("dy") else { return nil }
            return .event(.edgeRelease(dy: dy, vy: num("vy") ?? 0))
        case "complete":
            let r = (body["result"] as? String).flatMap(InterruptResult.init(rawValue:)) ?? .done
            return .complete(r == .skipped ? .done : r)   // skipping is the app's button, not the page's
        default:
            return nil
        }
    }

    static func sameOrigin(_ o: WKSecurityOrigin, _ url: URL) -> Bool {
        let scheme = (url.scheme ?? "").lowercased()
        guard o.protocol.lowercased() == scheme else { return false }
        if url.isFileURL { return true }   // pack-local page; file origins carry no host
        let port = url.port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : 0)
        let oPort = o.port == 0 ? (scheme == "https" ? 443 : scheme == "http" ? 80 : 0) : o.port
        return o.host.lowercased() == (url.host ?? "").lowercased() && oPort == port
    }

    /// Injected at document start into bridged pages. `ScrollGate.unlocked` mirrors the card;
    /// a `scrollgate` event fires on window whenever it changes.
    static let pageAPI = """
    (function(){
      if (window.ScrollGate) return;
      function post(m){ try { window.webkit.messageHandlers.scrollgate.postMessage(m); } catch (e) {} }
      window.ScrollGate = {
        unlocked: false,
        state: function(index, count){ post({type:'state', index:index, count:count}); },
        edgeDrag: function(dy){ post({type:'edgeDrag', dy:dy}); },
        edgeRelease: function(dy, vy){ post({type:'edgeRelease', dy:dy, vy:vy || 0}); },
        complete: function(result){ post({type:'complete', result:result || 'done'}); },
        _set: function(s){
          this.unlocked = !!s.unlocked;
          window.dispatchEvent(new CustomEvent('scrollgate', {detail: {unlocked: this.unlocked}}));
        }
      };
    })();
    """

    static func setStateJS(unlocked: Bool) -> String {
        "window.ScrollGate && window.ScrollGate._set({unlocked: \(unlocked)}); 0"
    }
}
