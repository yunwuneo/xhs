import SwiftUI
import WebKit

struct XHSWebLogin: View {
    let client: ProxyClient
    let onVerified: (UserProfile) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var configuration = WebLoginConfiguration()
    @State private var submitting = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                LoginBrowser(configuration: configuration) {
                    error = "无法加载小红书网页登录页，请检查网络后重试。"
                }
                .id(configuration.id)

                VStack(alignment: .leading, spacing: 10) {
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    Text("在小红书网页完成验证后，确认将这个账号的会话交给私有代理。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await submitSession() }
                    } label: {
                        HStack {
                            if submitting { ProgressView().controlSize(.small) }
                            Text("验证登录并接入")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(submitting)
                }
                .padding()
                .background(.regularMaterial)
            }
            .navigationTitle("小红书网页登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(submitting)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("重新加载", systemImage: "arrow.clockwise") {
                        error = nil
                        configuration = WebLoginConfiguration()
                    }
                    .labelStyle(.iconOnly)
                    .disabled(submitting)
                }
            }
        }
        .interactiveDismissDisabled(submitting)
    }

    private func submitSession() async {
        guard !submitting else { return }
        submitting = true
        error = nil
        defer { submitting = false }

        do {
            let cookies = await configuration.store.httpCookieStore.allCookies()
            let proxyCookies = WebLoginConfiguration.proxyCookies(from: cookies)
            guard proxyCookies["a1"] != nil, proxyCookies["web_session"] != nil else {
                throw ProxyError.signInRequired
            }
            let profile = try await client.submitWebSession(cookies: proxyCookies)
            try onVerified(profile)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

@MainActor
private final class WebLoginConfiguration: Identifiable {
    let id = UUID()
    let store = WKWebsiteDataStore.nonPersistent()

    static func proxyCookies(from cookies: [HTTPCookie]) -> [String: String] {
        let apiHost = "edith.xiaohongshu.com"
        var result: [String: String] = [:]
        for cookie in cookies where cookie.path == "/" {
            let domain = cookie.domain.lowercased()
            let shared = domain.hasPrefix(".") && apiHost.hasSuffix(domain)
            guard (domain == apiHost || shared), cookie.expiresDate.map({ $0 > Date() }) ?? true else {
                continue
            }
            if domain == apiHost || result[cookie.name] == nil {
                result[cookie.name] = cookie.value
            }
        }
        return result
    }
}

private struct LoginBrowser: UIViewRepresentable {
    let configuration: WebLoginConfiguration
    let onLoadFailure: () -> Void

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = configuration.store
        settings.defaultWebpagePreferences.preferredContentMode = .desktop
        let browser = WKWebView(frame: .zero, configuration: settings)
        browser.navigationDelegate = context.coordinator
        browser.load(URLRequest(url: URL(string: "https://www.xiaohongshu.com/explore")!))
        return browser
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onLoadFailure: onLoadFailure) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onLoadFailure: () -> Void

        init(onLoadFailure: @escaping () -> Void) {
            self.onLoadFailure = onLoadFailure
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            if navigationAction.targetFrame?.isMainFrame == false {
                return .allow
            }
            guard let url = navigationAction.request.url,
                  url.scheme == "https",
                  let host = url.host?.lowercased(),
                  host == "xiaohongshu.com" || host.hasSuffix(".xiaohongshu.com") else {
                return .cancel
            }
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            reportLoadFailure(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            reportLoadFailure(error)
        }

        private func reportLoadFailure(_ error: Error) {
            let failure = error as NSError
            if failure.domain == NSURLErrorDomain, failure.code == NSURLErrorCancelled { return }
            onLoadFailure()
        }
    }
}
