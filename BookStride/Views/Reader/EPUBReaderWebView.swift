import SwiftUI
import WebKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

#if canImport(UIKit)
struct EPUBReaderWebView: UIViewRepresentable {
    let chapterKey: String
    let htmlContent: String
    let theme: ReaderPaperTheme
    let fontSize: Double
    let lineHeight: Double
    let onTapContent: () -> Void
    let onUserInteraction: () -> Void

    func makeCoordinator() -> EPUBWebViewCoordinator {
        EPUBWebViewCoordinator(
            onTapContent: onTapContent,
            onUserInteraction: onUserInteraction
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let userContentController = WKUserContentController()
        userContentController.add(context.coordinator, name: EPUBWebViewCoordinator.handlerName)
        config.userContentController = userContentController

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        context.coordinator.configure(
            webView: webView,
            chapterKey: chapterKey,
            rawHTML: htmlContent,
            theme: theme,
            fontSize: fontSize,
            lineHeight: lineHeight
        )
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.configure(
            webView: webView,
            chapterKey: chapterKey,
            rawHTML: htmlContent,
            theme: theme,
            fontSize: fontSize,
            lineHeight: lineHeight
        )
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: EPUBWebViewCoordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(
            forName: EPUBWebViewCoordinator.handlerName
        )
    }
}
#elseif canImport(AppKit)
struct EPUBReaderWebView: NSViewRepresentable {
    let chapterKey: String
    let htmlContent: String
    let theme: ReaderPaperTheme
    let fontSize: Double
    let lineHeight: Double
    let onTapContent: () -> Void
    let onUserInteraction: () -> Void

    func makeCoordinator() -> EPUBWebViewCoordinator {
        EPUBWebViewCoordinator(
            onTapContent: onTapContent,
            onUserInteraction: onUserInteraction
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let userContentController = WKUserContentController()
        userContentController.add(context.coordinator, name: EPUBWebViewCoordinator.handlerName)
        config.userContentController = userContentController

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.configure(
            webView: webView,
            chapterKey: chapterKey,
            rawHTML: htmlContent,
            theme: theme,
            fontSize: fontSize,
            lineHeight: lineHeight
        )
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.configure(
            webView: webView,
            chapterKey: chapterKey,
            rawHTML: htmlContent,
            theme: theme,
            fontSize: fontSize,
            lineHeight: lineHeight
        )
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: EPUBWebViewCoordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(
            forName: EPUBWebViewCoordinator.handlerName
        )
    }
}
#endif

@MainActor
final class EPUBWebViewCoordinator: NSObject, WKScriptMessageHandler {
    static let handlerName = "bookstrideReader"

    private let onTapContent: () -> Void
    private let onUserInteraction: () -> Void

    private var lastChapterKey: String?
    private var lastTheme: ReaderPaperTheme?
    private var lastFontSize: Double?
    private var lastLineHeight: Double?

    init(
        onTapContent: @escaping () -> Void,
        onUserInteraction: @escaping () -> Void
    ) {
        self.onTapContent = onTapContent
        self.onUserInteraction = onUserInteraction
        super.init()
    }

    func configure(
        webView: WKWebView,
        chapterKey: String,
        rawHTML: String,
        theme: ReaderPaperTheme,
        fontSize: Double,
        lineHeight: Double
    ) {
        if lastChapterKey != chapterKey {
            lastChapterKey = chapterKey
            lastTheme = theme
            lastFontSize = fontSize
            lastLineHeight = lineHeight
            let wrapped = Self.wrapHTML(
                rawHTML: rawHTML,
                theme: theme,
                fontSize: fontSize,
                lineHeight: lineHeight
            )
            webView.loadHTMLString(wrapped, baseURL: nil)
            return
        }

        if lastTheme != theme || lastFontSize != fontSize || lastLineHeight != lineHeight {
            lastTheme = theme
            lastFontSize = fontSize
            lastLineHeight = lineHeight
            let js = """
            document.documentElement.style.setProperty('--bg', '\(theme.backgroundHex)');
            document.documentElement.style.setProperty('--fg', '\(theme.textHex)');
            document.documentElement.style.setProperty('--fs', '\(Int(fontSize))px');
            document.documentElement.style.setProperty('--lh', '\(String(format: "%.2f", lineHeight))');
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        let body = message.body as? String ?? ""
        onUserInteraction()
        if body == "tap" {
            onTapContent()
        }
    }

    private static func wrapHTML(
        rawHTML: String,
        theme: ReaderPaperTheme,
        fontSize: Double,
        lineHeight: Double
    ) -> String {
        let sanitized = sanitizeScriptTags(in: extractBodyOrFragment(rawHTML))
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=3.0" />
        <style>
          :root {
            --bg: \(theme.backgroundHex);
            --fg: \(theme.textHex);
            --fs: \(Int(fontSize))px;
            --lh: \(String(format: "%.2f", lineHeight));
          }
          html, body {
            margin: 0;
            padding: 0;
            background-color: var(--bg);
            color: var(--fg);
            font-family: "Kohinoor Bangla", "Bangla Sangam MN", "Noto Serif Bengali", "Iowan Old Style", Palatino, Georgia, serif;
            font-size: var(--fs);
            line-height: var(--lh);
            -webkit-text-size-adjust: 100%;
          }
          .bookstride-chapter {
            max-width: 720px;
            margin: 0 auto;
            padding: 56px 24px 96px 24px;
            overflow-wrap: break-word;
          }
          h1, h2, h3, h4 {
            line-height: 1.3;
            margin-top: 1.4em;
            margin-bottom: 0.6em;
          }
          p {
            margin-top: 0;
            margin-bottom: 0.9em;
            text-align: justify;
          }
          img, svg {
            max-width: 100%;
            height: auto;
            display: block;
            margin: 16px auto;
          }
          a {
            color: #4A7C59;
          }
        </style>
        </head>
        <body>
          <article class="bookstride-chapter">
            \(sanitized)
          </article>
          <script>
            (function() {
              var lastScroll = 0;
              window.addEventListener('scroll', function() {
                var now = Date.now();
                if (now - lastScroll > 1500) {
                  lastScroll = now;
                  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bookstrideReader) {
                    window.webkit.messageHandlers.bookstrideReader.postMessage('scroll');
                  }
                }
              }, { passive: true });
              document.addEventListener('click', function(e) {
                var target = e.target;
                if (target && target.closest && target.closest('a')) { return; }
                var sel = window.getSelection ? window.getSelection().toString() : '';
                if (sel && sel.length > 0) { return; }
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bookstrideReader) {
                  window.webkit.messageHandlers.bookstrideReader.postMessage('tap');
                }
              }, { passive: true });
            })();
          </script>
        </body>
        </html>
        """
    }

    private static func extractBodyOrFragment(_ html: String) -> String {
        if let bodyStartRange = html.range(of: "<body[^>]*>", options: [.regularExpression, .caseInsensitive]),
           let bodyEndRange = html.range(of: "</body>", options: [.caseInsensitive, .backwards], range: bodyStartRange.upperBound..<html.endIndex) {
            return String(html[bodyStartRange.upperBound..<bodyEndRange.lowerBound])
        }
        return html
    }

    private static func sanitizeScriptTags(in html: String) -> String {
        html.replacingOccurrences(
            of: "(?is)<script\\b[^>]*>.*?</script>",
            with: "",
            options: .regularExpression
        )
    }
}
