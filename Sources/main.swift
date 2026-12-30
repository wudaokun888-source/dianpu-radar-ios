import UIKit
import WebKit
import Photos
import SafariServices

// 电商雷达 · iOS 原生壳（WKWebView）
// 与安卓端功能对齐：原生登录桥、断网离线整包、9 秒看门狗、CSV 导出走系统分享、收款码存相册
// iOS 额外：外部规则链接自动用 Safari 打开、下拉刷新、左右侧滑返回、全屏无地址栏
// 编译：build.sh（GitHub Actions 的 macOS 机器，无需开发者账号）

let SITE_URL = "https://4mqm40jpsakgf.doubao.link/app/app_17kv91nxk98"
let SITE_HOST = "4mqm40jpsakgf.doubao.link"
let WATCHDOG_SECONDS: Double = 9

private func bgColor() -> UIColor {
    return UIColor(red: 0.965, green: 0.957, blue: 0.937, alpha: 1)
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.backgroundColor = bgColor()
        w.rootViewController = RadarViewController()
        w.makeKeyAndVisible()
        window = w
        return true
    }
}

final class RadarViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    private var webView: WKWebView!
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var watchdog: DispatchWorkItem?
    private var settled = false
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 25
        return URLSession(configuration: c)
    }()

    private var bridgeScript: String {
        return """
        window.__iosApp=1;
        window.__iosVer='1.20';
        (function(){
          var seq=0, cbs={};
          window.__iosCb=function(id, txt){
            var f=cbs[id]; if(!f) return; delete cbs[id];
            try{ f(txt) }catch(e){}
          };
          window.AppBridge={
            postJsonAsync:function(u,b,cb){
              var id='i'+(++seq); cbs[id]=cb;
              try{ window.webkit.messageHandlers.net.postMessage({id:id,u:String(u||''),b:String(b||'')}) }
              catch(e){ try{ cb('') }catch(x){} }
            },
            copy:function(t){
              try{ window.webkit.messageHandlers.copy.postMessage(String(t||'')) }catch(e){}
            },
            downloadFile:function(u,n){
              try{ window.webkit.messageHandlers.download.postMessage({u:String(u||''),n:String(n||'')}); return true }
              catch(e){ return false }
            }
          };
        })();
        """
    }

    // cloudPost 改走异步原生桥，彻底避开 WebView 跨域（网页版仍用 fetch）
    private var hookScript: String {
        return """
        (function(){
          var orig = window.cloudPost;
          if(typeof orig!=='function') return;
          window.cloudPost = function(payload, cb){
            if(window.AppBridge && AppBridge.postJsonAsync){
              try{ if(payload && !payload.did && typeof devId==='function') payload.did = devId(); }catch(e){}
              var body='{}', url='';
              try{ body = JSON.stringify(payload) }catch(e){ body='{}' }
              try{ url = (typeof authUrl==='function') ? authUrl() : '' }catch(e){ url='' }
              if(!/^https?:\\/\\//.test(url)){ return orig(payload, cb); }
              AppBridge.postJsonAsync(url, body, function(txt){
                if(!txt){ cb(null,'net'); return; }
                try{ cb(JSON.parse(txt), null) }catch(e){ cb(null,'net') }
              });
              return;
            }
            return orig(payload, cb);
          };
        })();
        """
    }

    private var blobSaverScript: String {
        return """
        (function(){
          var click = HTMLAnchorElement.prototype.click;
          HTMLAnchorElement.prototype.click = function(){
            try{
              if(this.href && this.href.indexOf('blob:')===0 && this.download){
                var name = this.download;
                fetch(this.href).then(function(r){return r.text()}).then(function(t){
                  window.webkit.messageHandlers.savefile.postMessage({name:name, text:t});
                }).catch(function(){ click.call(this); });
                return;
              }
            }catch(e){}
            return click.call(this);
          };
        })();
        """
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = bgColor()

        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()

        let ucc = cfg.userContentController
        ucc.addUserScript(WKUserScript(source: bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: hookScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: blobSaverScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        for name in ["savefile", "saveimg", "net", "copy", "download"] {
            ucc.add(self, name: name)
        }

        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = bgColor()
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(onPullRefresh), for: .valueChanged)
        webView.scrollView.addSubview(refresh)

        spinner.color = .gray
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        spinner.startAnimating()

        loadRemote()
    }

    // MARK: - 加载

    private func loadRemote() {
        guard let url = URL(string: SITE_URL) else { loadOffline(); return }
        var req = URLRequest(url: url)
        req.cachePolicy = .useProtocolCachePolicy
        req.timeoutInterval = 25
        settled = false
        armWatchdog()
        webView.load(req)
    }

    private func armWatchdog() {
        watchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, !self.settled else { return }
            self.settled = true
            self.loadOffline()
        }
        watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + WATCHDOG_SECONDS, execute: item)
    }

    private func loadOffline() {
        watchdog?.cancel()
        guard let u = Bundle.main.url(forResource: "offline", withExtension: "html") else {
            showNetError()
            return
        }
        webView.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent())
    }

    @objc private func onPullRefresh() {
        if webView.url?.isFileURL == true { loadRemote() } else { webView.reload() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.webView.scrollView.refreshControl?.endRefreshing()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        settled = true
        watchdog?.cancel()
        spinner.stopAnimating()
        webView.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        spinner.stopAnimating()
        if (error as NSError).code == NSURLErrorCancelled { return }
        if webView.url?.isFileURL == true { return }
        settled = true
        loadOffline()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        spinner.stopAnimating()
        if (error as NSError).code == NSURLErrorCancelled { return }
    }

    // 外站链接（淘宝规则、京东规则等）交给 Safari，避免 WebView 里被拦或白屏
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
        let scheme = (url.scheme ?? "").lowercased()
        let host = (url.host ?? "").lowercased()
        if navigationAction.navigationType == .linkActivated, scheme == "http" || scheme == "https",
           host != SITE_HOST {
            openInSafari(url)
            decisionHandler(.cancel)
            return
        }
        if scheme != "http" && scheme != "https" && scheme != "file" && scheme != "about" {
            if UIApplication.shared.canOpenURL(url) { UIApplication.shared.open(url) }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    private func openInSafari(_ url: URL) {
        if #available(iOS 16, *) {
            let cfg = SFSafariViewController.Configuration()
            cfg.entersReaderIfAvailable = false
            let vc = SFSafariViewController(url: url, configuration: cfg)
            present(vc, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }

    // target=_blank 一律当前页打开，点了不会没反应
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    // MARK: - 原生桥

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "savefile":
            guard let body = message.body as? [String: Any],
                  let text = body["text"] as? String else { return }
            let name = (body["name"] as? String) ?? "电商雷达.csv"
            let safeName = name.replacingOccurrences(of: "/", with: "-")
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(safeName)
            do {
                try text.data(using: .utf8)?.write(to: tmp)
                share([tmp])
            } catch { toast("文件保存失败") }

        case "saveimg":
            guard let body = message.body as? [String: Any],
                  let b64 = body["b64"] as? String else { return }
            saveImage(b64)

        case "copy":
            let text = (message.body as? String) ?? ""
            UIPasteboard.general.string = text
            toast("已复制")

        case "download":
            guard let body = message.body as? [String: Any],
                  let us = body["u"] as? String, let url = URL(string: us) else { return }
            let name = (body["n"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "下载文件"
            downloadFile(url: url, name: name)

        case "net":
            guard let body = message.body as? [String: Any],
                  let cid = body["id"] as? String,
                  let us = body["u"] as? String, let url = URL(string: us) else { return }
            let payload = (body["b"] as? String) ?? "{}"
            postJSON(url: url, body: payload, callbackId: cid)

        default: break
        }
    }

    private func postJSON(url: URL, body: String, callbackId: String) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body.data(using: .utf8)
        session.dataTask(with: req) { [weak self] data, _, _ in
            var txt = ""
            if let data = data, let s = String(data: data, encoding: .utf8) { txt = s }
            guard let self = self else { return }
            let literal = self.jsString(txt)
            DispatchQueue.main.async {
                self.webView.evaluateJavaScript("window.__iosCb && window.__iosCb(\(self.jsString(callbackId)), \(literal));",
                                               completionHandler: nil)
            }
        }.resume()
    }

    private func jsString(_ s: String) -> String {
        if let d = try? JSONSerialization.data(withJSONObject: [s], options: []),
           let arr = String(data: d, encoding: .utf8), arr.count >= 2 {
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }

    private func downloadFile(url: URL, name: String) {
        session.downloadTask(with: url) { [weak self] tmp, _, err in
            guard let self = self else { return }
            guard let tmp = tmp, err == nil else {
                DispatchQueue.main.async { self.toast("下载失败，试试网络") }
                return
            }
            let safe = name.replacingOccurrences(of: "/", with: "-")
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.moveItem(at: tmp, to: dest)
                DispatchQueue.main.async { self.share([dest]) }
            } catch {
                DispatchQueue.main.async { self.toast("保存失败") }
            }
        }.resume()
    }

    private func share(_ items: [Any]) {
        DispatchQueue.main.async {
            let ac = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let pop = ac.popoverPresentationController {
                pop.sourceView = self.view
                pop.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
                pop.permittedArrowDirections = []
            }
            self.present(ac, animated: true)
        }
    }

    private func saveImage(_ dataURL: String) {
        let raw = dataURL.components(separatedBy: ",").last ?? dataURL
        guard let data = Data(base64Encoded: raw, options: .ignoreUnknownCharacters),
              let img = UIImage(data: data) else { toast("图片读取失败"); return }
        let add: () -> Void = {
            UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
            self.toast("已存到相册")
        }
        if #available(iOS 14, *) {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                DispatchQueue.main.async {
                    if status == .authorized || status == .limited { add() }
                    else { self.toast("请在设置里允许访问照片") }
                }
            }
        } else {
            PHPhotoLibrary.requestAuthorization { status in
                DispatchQueue.main.async {
                    if status == .authorized { add() } else { self.toast("请在设置里允许访问照片") }
                }
            }
        }
    }

    // MARK: - 兜底页 / 提示

    private func showNetError() {
        spinner.stopAnimating()
        let html = """
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <style>body{font-family:-apple-system,"PingFang SC";background:#F6F4EF;color:#12100D;
        display:flex;align-items:center;justify-content:center;height:100vh;margin:0;text-align:center}
        .b{max-width:260px}.t{font-size:15px;font-weight:600;margin-bottom:8px}
        .s{font-size:12px;color:#988F82;line-height:1.8;margin-bottom:16px}
        a{display:inline-block;background:#14110D;color:#fff;text-decoration:none;
        padding:12px 26px;border-radius:12px;font-size:14px}</style></head>
        <body><div class="b"><div class="t">没连上网络</div>
        <div class="s">检查一下手机数据或 Wi-Fi，然后重试</div>
        <a href="\(SITE_URL)">重新加载</a></div></body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: SITE_URL))
    }

    private func toast(_ text: String) {
        let lb = UILabel()
        lb.text = text
        lb.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        lb.textColor = .white
        lb.backgroundColor = UIColor(white: 0.07, alpha: 0.92)
        lb.textAlignment = .center
        lb.numberOfLines = 0
        lb.layer.cornerRadius = 11
        lb.layer.masksToBounds = true
        lb.alpha = 0
        lb.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(lb)
        NSLayoutConstraint.activate([
            lb.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            lb.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            lb.widthAnchor.constraint(lessThanOrEqualToConstant: 260)
        ])
        lb.layoutIfNeeded()
        UIView.animate(withDuration: 0.18, animations: { lb.alpha = 1 }) { _ in
            UIView.animate(withDuration: 0.25, delay: 1.3, options: [], animations: { lb.alpha = 0 }) { _ in
                lb.removeFromSuperview()
            }
        }
    }
}
