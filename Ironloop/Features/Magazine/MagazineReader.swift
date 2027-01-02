import SafariServices
import SwiftUI
import WebKit

/// An issue, full screen. It opens where it was left, also on the other device.
struct MagazineReader: View {
    let issue: MagazineIssue
    @ObservedObject private var store = MagazineStore.shared
    @StateObject private var pager = MagazinePager()
    @State private var problem: String?
    @State private var link: MagazineLink?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(magazine: issue.color).ignoresSafeArea()
            MagazinePage(pager: pager)
                .ignoresSafeArea()
                .opacity(pager.ready ? 1 : 0)
            if let problem {
                VStack(spacing: 16) {
                    Text(problem).multilineTextAlignment(.center)
                    Button("Try again") { Task { await load() } }.buttonStyle(.bordered)
                }
                .foregroundStyle(Color(magazine: issue.ink))
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !pager.ready {
                ProgressView().tint(Color(magazine: issue.ink)).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if pager.bars || !pager.ready {
                Button { Task { await close() } } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .padding(.trailing, 16)
                .padding(.top, 8)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("magazine.close")
                .transition(.opacity)
            }
        }
        .statusBarHidden(!pager.bars)
        .animation(.easeOut(duration: 0.2), value: pager.bars)
        .task { await load() }
        .onAppear {
            pager.keep = { store.keep(issue.id, place: $0, read: $1) }
            pager.follow = { link = MagazineLink(url: $0) }
        }
        .onChange(of: phase) { _, now in
            if now == .background { Task { await pager.note(); await store.send() } }
        }
        .sheet(item: $link) { SafariPage(url: $0.url).ignoresSafeArea() }
    }

    private func load() async {
        problem = nil
        do {
            pager.show(try await store.page(issue), at: issue.place ?? "")
        } catch {
            problem = error.localizedDescription
        }
    }

    private func close() async {
        await pager.note()
        dismiss()
        await store.send()
    }
}

private struct MagazineLink: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// A page on the web, over the app.
struct SafariPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ c: SFSafariViewController, context: Context) {}
}

private struct MagazinePage: UIViewRepresentable {
    let pager: MagazinePager
    func makeUIView(context: Context) -> WKWebView { pager.web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

/// Tells when it got another width. Its bounds can't be observed reliably.
private final class TurningWebView: WKWebView {
    var turned: () -> Void = {}
    private var width: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        let was = width
        width = bounds.width
        if was > 0, width > 0, was != width { turned() }
    }
}

/// The page and where the reader is on it. The place is a paragraph and how far into it, so it
/// means the same on a phone, on an iPad and after turning it.
@MainActor
final class MagazinePager: NSObject, ObservableObject, WKNavigationDelegate {
    let web: WKWebView
    @Published private(set) var ready = false
    /// The close button and the clock: gone while reading on, back after scrolling up a little.
    @Published private(set) var bars = true
    var keep: (String, Bool) -> Void = { _, _ in }
    var follow: (URL) -> Void = { _ in }

    private var place = ""
    private var turning = false
    private var lastY: CGFloat = 0
    private var watches: [NSKeyValueObservation] = []
    private var later: Task<Void, Never>?

    private static let parts = "const all=[...document.querySelectorAll('p,h1,h2,h3,li,svg,table')];"

    override init() {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        // An issue has no scripts. The app's own, below, run apart from the page.
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        c.dataDetectorTypes = []
        let view = TurningWebView(frame: .zero, configuration: c)
        web = view
        super.init()
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        web.navigationDelegate = self
        watches = [
            web.scrollView.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.moved() } },
        ]
        view.turned = { [weak self] in self?.turned() }
    }

    func show(_ html: String, at: String) {
        place = at
        web.loadHTMLString(MagazineShelf.sealed(html), baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task {
            await go(to: place)
            lastY = web.scrollView.contentOffset.y
            ready = true
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if url.scheme == "about" { return .allow }
        if action.navigationType == .linkActivated, url.scheme == "https" || url.scheme == "http" { follow(url) }
        return .cancel
    }

    /// How much of the page the camera and the clock lie over: what is under them isn't where one reads.
    private var covered: Double { Double(web.safeAreaInsets.top) }

    private func go(to place: String) async {
        let p = place.split(separator: ":").compactMap { Double($0) }
        let js = Self.parts + "await document.fonts.ready; const e=all[n]; if(e){const r=e.getBoundingClientRect(); window.scrollTo(0,r.top+window.scrollY+f*r.height-t)}"
        _ = try? await web.callAsyncJavaScript(p.count == 2 ? js : "await document.fonts.ready", arguments: ["n": p.first ?? 0, "f": p.last ?? 0, "t": covered], contentWorld: .defaultClient)
    }

    private func turned() {
        guard ready else { return }
        later?.cancel()
        turning = true
        let at = place
        later = Task {
            // The page is laid out for the new width first, and the system moves it once more at the end.
            for wait in [120, 300, 500] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard !Task.isCancelled else { return }
                // A finger on the page knows better.
                if web.scrollView.isTracking || web.scrollView.isDecelerating { break }
                if !at.isEmpty { await go(to: at) }
                guard !Task.isCancelled else { return }
            }
            lastY = web.scrollView.contentOffset.y
            turning = false
        }
    }

    private func moved() {
        guard ready, !turning else { return }
        let s = web.scrollView, y = s.contentOffset.y
        let end = y + s.bounds.height >= s.contentSize.height - 40
        if y < 40 || end || y < lastY - 30 {
            if !bars { bars = true }
        } else if y > lastY + 12, bars {
            bars = false
        }
        if bars ? y < lastY || y > lastY + 12 : y > lastY || y < lastY - 30 { lastY = y }
        later?.cancel()
        // Soon, as the iPad may be turned right after: then the place has to be known.
        later = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            await note()
        }
    }

    /// Keeps where the top of the screen is. At the very end the issue is read, and opens at its cover next time.
    func note() async {
        guard ready, !turning else { return }
        let s = web.scrollView
        if s.contentOffset.y + s.bounds.height >= s.contentSize.height - 40 {
            place = ""
            keep("", true)
            return
        }
        guard s.contentOffset.y > 40 else {
            place = ""
            keep("", false)
            return
        }
        let js = Self.parts + "const n=all.findIndex(e=>e.getBoundingClientRect().bottom>t+1); if(n<0)return ''; const r=all[n].getBoundingClientRect(); return n+':'+Math.max(0,(t-r.top)/Math.max(1,r.height)).toFixed(3)"
        guard let at = try? await web.callAsyncJavaScript(js, arguments: ["t": covered], contentWorld: .defaultClient) as? String, !at.isEmpty else { return }
        place = at
        keep(at, false)
    }
}
