import UIKit
import WebKit

class WebViewController: UIViewController, WKUIDelegate {
    let webView: WKWebView
    let bridge = WiwyBridge()
    private let statusLabel = UILabel()

    override var prefersStatusBarHidden: Bool { return true }

    init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(bridge, name: "wiwy")
        if let catalogScript = CatalogService.bootstrapScriptSource() {
            config.userContentController.addUserScript(WKUserScript(
                source: catalogScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
        }
        config.userContentController.addUserScript(WKUserScript(
            source: WiwyBridge.bootstrapScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init(nibName: nil, bundle: nil)
        self.bridge.owner = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 5/255, green: 9/255, blue: 18/255, alpha: 1)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.uiDelegate = self
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.text = "WiwyXuper 2.0.7 · iniciando…"
        statusLabel.textColor = .white
        statusLabel.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        statusLabel.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusLabel.isUserInteractionEnabled = false
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            statusLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            statusLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 26)
        ])

        DispatchQueue.global(qos: .userInitiated).async {
            self.bridge.start()
        }
        let base = Bundle.main.bundleURL
        let page = base.appendingPathComponent("index.html")
        webView.loadFileURL(page, allowingReadAccessTo: base)
    }

    func setStatus(_ text: String, hide: Bool = false) {
        DispatchQueue.main.async {
            self.statusLabel.text = text
            self.statusLabel.isHidden = hide
        }
    }

    func presentPlayer(name: String, items: [[String: Any]]) {
        let vc = PlayerViewController(name: name, items: items)
        vc.onClose = { [weak self] in
            self?.bridge.playerClosed()
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        nav.setNavigationBarHidden(true, animated: false)
        present(nav, animated: true)
    }

    func dismissPlayer() {
        if presentedViewController != nil {
            dismiss(animated: true)
        }
    }
}
