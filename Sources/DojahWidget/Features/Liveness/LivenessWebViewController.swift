//
//  LivenessWebViewController.swift
//

import UIKit
import WebKit

/// Hosts the Dojah liveness page. A passing frame still goes through the existing image check.
final class LivenessWebViewController: DJBaseViewController {
    private let viewModel: SelfieVideoKYCViewModel
    private var webView: WKWebView?
    private var remounts = 0
    private var didTearDown = false
    private var pausedForCover = false

    init(viewModel: SelfieVideoKYCViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
        kviewModel = viewModel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        poweredView.isHidden = true
        let webView = makeWebView()
        self.webView = webView
        view.addSubview(webView)
        webView.anchor(
            top: navView.bottomAnchor,
            leading: view.leadingAnchor,
            bottom: view.bottomAnchor,
            trailing: view.trailingAnchor
        )
        view.bringSubviewToFront(navView)
        loadHostPage(in: webView)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        poweredView.isHidden = true
        if pausedForCover {
            pausedForCover = false
            webView?.evaluateJavaScript("startLiveness();", completionHandler: nil)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || isBeingDismissed {
            tearDownWebView()
            return
        }
        if presentedViewController is LoaderViewController {
            return
        }
        pausedForCover = true
        webView?.evaluateJavaScript(
            "try { if (window.LivenessSDK) { LivenessSDK.destroy(); } } catch (e) {}",
            completionHandler: nil
        )
    }

    private func makeWebView() -> WKWebView {
        let contentController = WKUserContentController()
        contentController.add(self, name: Message.complete)
        contentController.add(self, name: Message.error)
        let bridge = WKUserScript(
            source: Self.androidBridgeScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        contentController.addUserScript(bridge)

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = contentController
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = true
        webView.backgroundColor = .white
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        return webView
    }

    private func loadHostPage(in webView: WKWebView) {
        guard
            let url = Bundle.module.url(forResource: "liveness_host", withExtension: "html"),
            let html = try? String(contentsOf: url, encoding: .utf8)
        else {
            showCaptureFailure()
            return
        }
        let page = html
            .replacingOccurrences(of: "__REFERENCE_ID__", with: safeReference(viewModel.preference.DJVerificationID))
            .replacingOccurrences(of: "__BRAND_COLOR__", with: safeBrandColor(viewModel.preference.DJAppConfig?.colorCode))
        webView.loadHTMLString(page, baseURL: Self.pageURL)
    }

    private func handleComplete(_ payload: String) {
        guard let result = LivenessWidgetResult.parse(payload) else {
            showCaptureFailure()
            return
        }
        kprint("Liveness finished session=\(result.sessionId ?? "") result=\(result.verdict ?? "") code=\(result.code ?? "")")
        switch result.verdict {
        case "Real":
            if !viewModel.submitHostedFrame(result.baseFrame ?? "") {
                retryOrFail(result.code)
            }
        case "Spoof":
            showCaptureFailure()
        case "Undecided":
            showToast(message: "This selfie needs a manual review.", type: .error)
        default:
            retryOrFail(result.code)
        }
    }

    private func handleError(_ payload: String) {
        let result = LivenessWidgetResult.parse(payload)
        kprint("Liveness loader failed code=\(result?.code ?? "")")
        if result?.code == "CAMERA_DENIED" {
            showToast(message: "We could not complete the selfie check. Please try again.", type: .error)
            return
        }
        retryOrFail(result?.code)
    }

    private func retryOrFail(_ code: String?) {
        guard remounts < Self.maxRemounts, let webView else {
            showCaptureFailure()
            return
        }
        remounts += 1
        showToast(message: "We could not complete the selfie check. Please try again.", type: .error)
        webView.evaluateJavaScript(
            "try { if (window.LivenessSDK) { LivenessSDK.destroy(); } } catch (e) {} startLiveness();",
            completionHandler: nil
        )
        kprint("Liveness remount code=\(code ?? "")")
    }

    private func showCaptureFailure() {
        showMessage(config: .error(message: DJSDKError.selfieVideoCouldNotBeCaptured.uiMessage))
    }

    private func tearDownWebView() {
        guard !didTearDown, let webView else { return }
        didTearDown = true
        webView.evaluateJavaScript(
            "try { if (window.LivenessSDK) { LivenessSDK.destroy(); } } catch (e) {}",
            completionHandler: nil
        )
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Message.complete)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Message.error)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    private func safeReference(_ verificationId: Int) -> String {
        let value = String(verificationId)
        return Self.referenceId.matches(value) && verificationId > 0 ? value : ""
    }

    private func safeBrandColor(_ raw: String?) -> String {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Self.brandColor.matches(value) ? value : ""
    }

    private enum Message {
        static let complete = "livenessComplete"
        static let error = "livenessError"
    }

    private static let pageURL = URL(string: "https://liveness.dojah.services/active_liveness/sdk/host.html")
    private static let maxRemounts = 2
    private static let referenceId = try! NSRegularExpression(pattern: "^[0-9]{1,12}$")
    private static let brandColor = try! NSRegularExpression(pattern: "^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$")
    private static let androidBridgeScript = """
    window.Android = {
      onComplete: function (payload) {
        window.webkit.messageHandlers.livenessComplete.postMessage(payload);
      },
      onError: function (payload) {
        window.webkit.messageHandlers.livenessError.postMessage(payload);
      }
    };
    """
}

private extension NSRegularExpression {
    func matches(_ value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return firstMatch(in: value, options: [], range: range) != nil
    }
}

extension LivenessWebViewController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let url = navigationAction.request.url
        kprint("Liveness navigation url=\(url?.absoluteString ?? "") mainFrame=\(isMainFrame) host=\(url?.host ?? "")")
        if isMainFrame, navigationAction.navigationType == .linkActivated, url?.host != "liveness.dojah.services" {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        kprint("Liveness page started url=\(webView.url?.absoluteString ?? "")")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        kprint("Liveness page finished url=\(webView.url?.absoluteString ?? "")")
    }
}

extension LivenessWebViewController: WKUIDelegate {
    @available(iOS 15.0, *)
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        let trusted = origin.host == "liveness.dojah.services"
        if trusted && type == .camera {
            decisionHandler(.grant)
        } else {
            decisionHandler(.deny)
        }
    }
}

extension LivenessWebViewController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let payload = message.body as? String ?? ""
        switch message.name {
        case Message.complete:
            handleComplete(payload)
        case Message.error:
            handleError(payload)
        default:
            break
        }
    }
}
