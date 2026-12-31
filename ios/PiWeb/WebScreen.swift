import UIKit
import WebKit
import UniformTypeIdentifiers

func openOutside(_ url: URL) {
    if let scheme = url.scheme, ["http", "https", "mailto"].contains(scheme) {
        UIApplication.shared.open(url)
    }
}

func jsString(_ s: String) -> String {
    if let data = try? JSONSerialization.data(withJSONObject: [s]),
       let arr = String(data: data, encoding: .utf8) {
        return String(arr.dropFirst().dropLast())
    }
    return "\"\""
}

/// Pi Web's page in a WKWebView, with the notification shim and downloads.
final class WebScreenController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate, UIDocumentPickerDelegate {
    var pairing: Pairing
    weak var model: AppModel?
    private(set) var webView: WKWebView!
    /// A tapped notification, until its computer answers.
    var pendingTap: (tag: String, path: String)? = nil
    private var uploadHandler: (([URL]?) -> Void)?
    private var downloadNames: [ObjectIdentifier: String] = [:]

    init(pairing: Pairing, model: AppModel) {
        self.pairing = pairing
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WebStores.shared.store(for: pairing)
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Notices.noServiceWorker, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: Notices.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.add(self, name: "piWebNotices")
        config.userContentController = ucc
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = false
        wv.isOpaque = false
        wv.backgroundColor = .white
        wv.scrollView.backgroundColor = .white
        webView = wv
        view = wv
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgePan(_:)))
        edge.edges = .left
        webView.addGestureRecognizer(edge)
        let path = pendingTap?.path ?? ""
        pendingTap = nil
        if let url = URL(string: pairing.origin + path) {
            webView.load(URLRequest(url: url))
        }
    }

    @objc private func edgePan(_ g: UIScreenEdgePanGestureRecognizer) {
        if g.state == .ended {
            if webView.canGoBack {
                webView.goBack()
            } else {
                model?.showComputers()
            }
        }
    }

    /// The page is to take itself for hidden while the app is in the background.
    func away(_ now: Bool) {
        webView.evaluateJavaScript("window.piWebAway?.\(\(now ? "true" : "false"))", completionHandler: nil)
    }

    /// The page that showed the notification opens the session itself; one loaded since then goes to its address.
    func tapped(tag: String, path: String) {
        let js = "window.Notification?.piWebTapped?.(\(jsString(tag))) === true"
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            var ok = false
            if let b = result as? Bool { ok = b } else if let n = result as? NSNumber { ok = n.boolValue }
            if !ok, let self = self, let url = URL(string: self.pairing.origin + path) {
                self.webView.load(URLRequest(url: url))
            }
        }
    }

    func reload() {
        webView.reload()
    }

    /// Keeps what the page shows for its card.
    func snapshot() {
        let cfg = WKSnapshotConfiguration()
        cfg.snapshotWidth = NSNumber(value: 360)
        webView.takeSnapshot(with: cfg) { [weak self] image, _ in
            guard let self = self, let image = image else { return }
            let id = self.pairing.id
            Pictures.shared.set(id, image: image)
            DispatchQueue.main.async { self.model?.picturesDidChange() }
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        if navigationAction.targetFrame?.isMainFrame == true {
            let s = url.absoluteString
            if s == pairing.origin || s.hasPrefix(pairing.origin + "/") {
                decisionHandler(.allow)
            } else {
                openOutside(url)
                decisionHandler(.cancel)
            }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.canShowMIMEType {
            decisionHandler(.allow)
        } else {
            decisionHandler(.download)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    private func handleNavigationError(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && (ns.code == 102 || ns.code == 101) { return }
        model?.pageFailed(pairing)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        model?.webCrashed(pairing)
    }

    // MARK: WKUIDelegate

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard presentedViewController == nil else { completionHandler(); return }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard presentedViewController == nil else { completionHandler(false); return }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        guard presentedViewController == nil else { completionHandler(nil); return }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(alert.textFields?.first?.text) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            let s = url.absoluteString
            if s == pairing.origin || s.hasPrefix(pairing.origin + "/") {
                webView.load(URLRequest(url: url))
            } else {
                openOutside(url)
            }
        }
        return nil
    }

    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        uploadHandler?(nil)
        uploadHandler = completionHandler
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = parameters.allowsMultipleSelection
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        uploadHandler?(urls)
        uploadHandler = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        uploadHandler?(nil)
        uploadHandler = nil
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "piWebNotices", let text = message.body as? String else { return }
        let count = model?.computers.count ?? 1
        NoticeCenter.shared.handle(computer: pairing, computerCount: count, message: text)
    }

    // MARK: WKDownloadDelegate

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var name = suggestedFilename.isEmpty ? "download" : suggestedFilename
        name = name.replacingOccurrences(of: "/", with: "_")
        downloadNames[ObjectIdentifier(download)] = name
        completionHandler(dir.appendingPathComponent(name))
    }

    func downloadDidFinish(_ download: WKDownload) {
        let name = downloadNames.removeValue(forKey: ObjectIdentifier(download)) ?? "download"
        model?.toast("Saved to Downloads: \(name)")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadNames.removeValue(forKey: ObjectIdentifier(download))
        model?.toast("The download failed")
    }
}
