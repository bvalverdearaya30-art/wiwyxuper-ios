import Foundation
import WebKit

final class WiwyBridge: NSObject, WKScriptMessageHandler {
    weak var owner: WebViewController?

    private let catalog = CatalogService()
    private let resolver = NotyitanResolver()
    private let proxy = HLSProxy()

    static let bootstrapScript = #"""
(function () {
  var seq = 0, cbs = {};
  function normalizeCatalog(raw) {
    if (!raw || raw.returnValue) { return raw; }
    var ch = raw.channels || [], i, countries = [], counts = {}, sports = 0, c, src, g, cat;
    for (i = 0; i < ch.length; i++) {
      c = ch[i];
      if (!c.url && c.options && c.options.length && c.options[0].url) { c.url = c.options[0].url; }
      if (c.country && countries.indexOf(c.country) < 0) { countries.push(c.country); }
      src = c.source || '';
      if (src) { counts[src] = (counts[src] || 0) + 1; }
      g = String(c.group || '').toLowerCase();
      cat = String(c.category || '').toLowerCase();
      if (g === 'deportes' || cat === 'deportes') { sports++; }
    }
    countries.sort();
    return { returnValue: true, version: '2.0.7', channels: ch, countries: countries,
             sources: { total: ch.length, sports: sports, counts: counts } };
  }
  window.WiwyNative = {
    call: function (method, params, ok, fail, timeoutMs) {
      if (method === 'catalog') {
        if (window.__WIWY_CATALOG__) {
          setTimeout(function () { if (ok) ok(normalizeCatalog(window.__WIWY_CATALOG__)); }, 0);
          return;
        }
        try {
          var xhr = new XMLHttpRequest();
          xhr.open('GET', 'all-catalog.json', true);
          xhr.onreadystatechange = function () {
            if (xhr.readyState !== 4) { return; }
            if (xhr.status === 200 || xhr.status === 0) {
              try { if (ok) { ok(normalizeCatalog(JSON.parse(xhr.responseText))); return; } } catch (e) { }
            }
            if (fail) { fail({ errorText: 'catalogo local no disponible' }); }
          };
          xhr.send();
          return;
        } catch (e) { }
      }
      var id = 'cb' + (++seq);
      cbs[id] = {
        ok: ok,
        fail: fail,
        timer: setTimeout(function () {
          delete cbs[id];
          if (fail) fail({ errorText: 'timeout' });
        }, timeoutMs || 15000)
      };
      window.webkit.messageHandlers.wiwy.postMessage({
        id: id,
        method: method,
        params: params || {}
      });
    },
    respond: function (msg) {
      var c = cbs[msg.id];
      if (!c) return;
      delete cbs[msg.id];
      if (c.timer) clearTimeout(c.timer);
      if (msg.returnValue === false) {
        if (c.fail) c.fail(msg);
      } else if (c.ok) {
        c.ok(msg);
      }
    }
  };
})();
"""#

    func start() {
        proxy.startSync()
        resolver.warmup()
    }

    func playerClosed() {
        DispatchQueue.main.async {
            self.owner?.webView.evaluateJavaScript("if (window.WiwyOnPlayerClosed) WiwyOnPlayerClosed();")
        }
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let method = body["method"] as? String,
              let callbackId = body["id"] as? String else { return }
        let params = body["params"] as? [String: Any] ?? [:]

        DispatchQueue.global(qos: .userInitiated).async {
            var result: [String: Any]
            do {
                result = try self.handle(method, params)
                if result["returnValue"] == nil { result["returnValue"] = true }
            } catch {
                result = [
                    "returnValue": false,
                    "errorText": error.localizedDescription
                ]
                if method == "catalog" {
                    self.owner?.setStatus("Error catálogo: \(error.localizedDescription)")
                }
            }
            let data = try? JSONSerialization.data(withJSONObject: result, options: [])
            let json = data.map { String(data: $0, encoding: .utf8) ?? "{}" } ?? "{}"
            DispatchQueue.main.async {
                self.owner?.webView.evaluateJavaScript("WiwyNative.respond(\(json));") { _, error in
                    if let error = error {
                        self.owner?.setStatus("Error puente: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private func handle(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        switch method {
        case "ping":
            return [
                "version": "2.0.7",
                "service": "com.wiwyxuper.deportivos.service",
                "luna": true
            ]

        case "diagnostics":
            return [
                "version": "2.0.7",
                "luna": true,
                "proxyPort": proxy.portNumber()
            ]

        case "catalog":
            let result = try catalog.catalog(force: (params["force"] as? Bool) ?? false)
            let count = (result["channels"] as? [[String: Any]])?.count ?? 0
            owner?.setStatus("Catálogo listo · \(count) canales", hide: true)
            return result

        case "countries", "categories", "channels", "search", "movies", "events":
            return try catalog.catalog(force: false)

        case "resolveLive", "resolve":
            let url = CatalogService.text(params["url"])
            guard !url.isEmpty else {
                return ["returnValue": false, "errorText": "url requerida"]
            }
            let headers = stringMap(params["headers"])

            if url.lowercased().hasPrefix("notyitan:") {
                let code = String(url.dropFirst("notyitan:".count))
                let stream = try resolver.resolve(channelCode: code)
                return try proxyResponse(url: stream.url, headers: stream.headers, resolvedBy: "notyitan")
            }
            if url.lowercased().hasPrefix("cristal:") {
                let code = String(url.dropFirst("cristal:".count))
                let stream = try resolveCristal(code)
                return try proxyResponse(url: stream.url, headers: stream.headers, resolvedBy: "cristal")
            }

            let lower = url.lowercased()
            let isHls = lower.contains(".m3u8") || !lower.contains(".mp4")
            if !isHls {
                return ["url": url, "proxyPath": "", "isHls": false, "mime": "video/mp4"]
            }
            return try proxyResponse(url: url, headers: headers, resolvedBy: "proxy")

        case "openPlayer":
            let items = params["items"] as? [[String: Any]] ?? []
            let name = CatalogService.text(params["name"])
            DispatchQueue.main.async {
                self.owner?.presentPlayer(name: name, items: items)
            }
            return [:]

        case "stopMedia", "back":
            DispatchQueue.main.async {
                self.owner?.dismissPlayer()
            }
            return [:]

        default:
            return [:]
        }
    }

    private func proxyResponse(url: String, headers: [String: String], resolvedBy: String) throws -> [String: Any] {
        proxy.startSync()
        let token = proxy.add(url, headers: headers, live: true)
        proxy.prefetch(token)
        return [
            "url": url,
            "proxyPath": proxy.baseURL() + "/media/\(token)/stream.m3u8",
            "isHls": true,
            "mime": "application/x-mpegurl",
            "resolvedBy": resolvedBy
        ]
    }

    private func resolveCristal(_ code: String) throws -> (url: String, headers: [String: String]) {
        let escaped = code.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? code
        let isMx = code.lowercased().hasSuffix("mx")
        let endpoint = isMx
            ? "https://tvf90.com/5.php?stream=\(escaped)"
            : "https://la18hd.su/vivo/canales.php?stream=\(escaped)"
        var headers = [
            "User-Agent": "Mozilla/5.0 (X11; Linux x86_64)",
            "Accept": "text/html,application/json,*/*"
        ]
        if isMx { headers["Referer"] = "https://tvf90.com/online.php?stream=\(code)" }

        let session = URLSession(configuration: .ephemeral, delegate: TrustAllSessionDelegate(), delegateQueue: nil)
        let semaphore = DispatchSemaphore(value: 0)
        var responseData: Data?
        var responseError: Error?
        var request = URLRequest(url: URL(string: endpoint)!, timeoutInterval: 20)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        session.dataTask(with: request) { data, _, error in
            responseData = data
            responseError = error
            semaphore.signal()
        }.resume()
        semaphore.wait()
        if let error = responseError { throw error }
        let text = String(data: responseData ?? Data(), encoding: .utf8) ?? ""
        let pattern = "\"src\"\\s*:\\s*\"([^\"]+\\.m3u8[^\"]*)\""
        let regex = try NSRegularExpression(pattern: pattern, options: [])
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else {
            throw NSError(domain: "Cristal", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cristal no devolvió HLS"])
        }
        let url = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: "\\/", with: "/")
        return (url, headers)
    }

    private func stringMap(_ value: Any?) -> [String: String] {
        guard let dict = value as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (key, item) in dict { out[key] = CatalogService.text(item) }
        return out
    }
}
