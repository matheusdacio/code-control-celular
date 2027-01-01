import SwiftUI
import UIKit
import WebKit

@main
struct CodeControlApp: App {
    var body: some Scene {
        WindowGroup { Screen().ignoresSafeArea().onAppear { UIApplication.shared.isIdleTimerDisabled = true } }
    }
}

/// A tela é a mesma página do navegador (index.html), guardada dentro do app. Aqui só entram o Bluetooth e a rede.
struct Screen: UIViewRepresentable {
    func makeCoordinator() -> Bridge { Bridge() }

    func makeUIView(context: Context) -> WKWebView {
        let bridge = context.coordinator
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(bridge, forURLScheme: "codecontrol")
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "code")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.07, green: 0.07, blue: 0.07, alpha: 1)
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.uiDelegate = bridge
        web.navigationDelegate = bridge
        bridge.web = web
        bridge.listenToPedal()
        var start = Bridge.home
        if let mac = UserDefaults.standard.string(forKey: "mac"), let url = URL(string: "?mac=" + mac, relativeTo: start) { start = url.absoluteURL } // só no teste: simctl launch … -mac 127.0.0.1
        web.load(URLRequest(url: start))
        return web
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// Atende os pedidos da página (ponte.js) e conta as novidades a ela com nativeEvent(...).
final class Bridge: NSObject, WKScriptMessageHandlerWithReply, WKURLSchemeHandler, WKUIDelegate, WKNavigationDelegate {
    static let home = URL(string: "codecontrol://app/")!
    weak var web: WKWebView?
    private lazy var radio = Radio(tell: { [weak self] in self?.tell($0) })
    private lazy var pedal = Pedal(tell: { [weak self] in self?.tell($0) })
    private lazy var net = Net(tell: { [weak self] in self?.tell($0) })

    func listenToPedal() { pedal.start() }

    func tell(_ event: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: event), let json = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("nativeEvent(\(json))", completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let m = message.body as? [String: Any], let what = m["do"] as? String else { return replyHandler(nil, "pedido inválido") }
        if what.hasPrefix("ble.") { radio.handle(what, m, replyHandler) } else { net.handle(what, m, replyHandler) }
    }

    // a página, de dentro do app
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let file = Bundle.main.url(forResource: "index", withExtension: "html"), let data = try? Data(contentsOf: file) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == Bridge.home.scheme ? .allow : .cancel)
    }
    /// O iOS pode derrubar a página por falta de memória: abre de novo, e ela religa sozinha.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.load(URLRequest(url: Bridge.home)) }

    // confirm(...) da página
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let top = webView.window?.rootViewController else { return completionHandler(false) }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "Sim", style: .default) { _ in completionHandler(true) })
        top.present(alert, animated: true)
    }
}
