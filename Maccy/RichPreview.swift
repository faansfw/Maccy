import AppKit
import Markdown
import SwiftUI

/// Formatted text for the preview: copied rich text (RTF or HTML) as is, and
/// plain text that looks like Markdown rendered with tables, lists and code.
enum RichPreview {
  // ponytail: size caps keep the main-thread HTML import fast; raise if big documents look plain.
  private static let maxHTMLBytes = 300_000
  private static let maxMarkdownBytes = 200_000

  static func make(for item: HistoryItem) -> NSAttributedString? {
    if let rtf = item.rtf, rtf.length > 0 {
      return normalized(rtf, keepBackgrounds: false)
    }

    if let data = item.htmlData, data.count < maxHTMLBytes,
       let html = String(data: data, encoding: .utf8),
       let attributed = attributed(html: sanitized(html)), attributed.length > 0 {
      return normalized(attributed, keepBackgrounds: false)
    }

    if let text = item.text, text.utf8.count < maxMarkdownBytes, looksLikeMarkdown(text),
       let attributed = attributed(html: page(HTMLFormatter.format(text))) {
      return normalized(attributed, keepBackgrounds: true)
    }

    return nil
  }

  private static let markdownSignals: [NSRegularExpression] = [
    #"^ {0,3}#{1,6}\s+\S"#,                       // heading
    #"^\s*\|?[^\n]*\|[^\n]*\n\s*\|?\s*:?-{3,}"#,  // table header + separator
    #"^ {0,3}```"#,                               // code fence
    #"\*\*[^*\n]+\*\*"#,                           // bold
    #"\[[^\]\n]+\]\([^)\s]+\)"#,                   // link
    #"(^\s*([-*+]|\d+\.)\s+\S[^\n]*\n){2,}"#       // list of 2+ items
  ].compactMap { try? NSRegularExpression(pattern: $0, options: [.anchorsMatchLines]) }

  static func looksLikeMarkdown(_ text: String) -> Bool {
    let range = NSRange(text.startIndex..., in: text)
    return markdownSignals.contains { $0.firstMatch(in: text, range: range) != nil }
  }

  private static func page(_ body: String) -> String {
    """
    <html><head><meta charset="utf-8"><style>
    body { font-family: -apple-system; font-size: 13px; }
    h1 { font-size: 20px; } h2 { font-size: 17px; } h3 { font-size: 15px; }
    p { margin: 4px 0; } ul, ol { margin: 4px 0; padding-left: 18px; } li { margin: 0; }
    table { border-collapse: collapse; width: 100%; }
    th, td { border: 1px solid #888888; padding: 3px 6px; }
    th { font-weight: bold; }
    code, pre { font-family: Menlo, monospace; font-size: 12px; background: rgba(128,128,128,0.18); }
    pre { padding: 6px; }
    blockquote { color: #888888; margin-left: 12px; }
    </style></head><body>\(body)</body></html>
    """
  }

  /// Copied HTML must not make the preview load anything from the network.
  private static func sanitized(_ html: String) -> String {
    let patterns = [
      #"<script\b[\s\S]*?</script>"#,
      #"<iframe\b[\s\S]*?</iframe>"#,
      #"<(img|link|video|audio|source|embed|object)\b[^>]*>"#,
      #"url\([^)]*\)"#
    ]
    return patterns.reduce(html) {
      $0.replacingOccurrences(of: $1, with: "", options: [.regularExpression, .caseInsensitive])
    }
  }

  private static func attributed(html: String) -> NSAttributedString? {
    guard let data = html.data(using: .utf8) else { return nil }
    return try? NSAttributedString(
      data: data,
      options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
      documentAttributes: nil
    )
  }

  /// Keeps the source's colors unless they would be unreadable on the
  /// popup's background, and drops page backgrounds from copied documents.
  private static func normalized(_ string: NSAttributedString, keepBackgrounds: Bool) -> NSAttributedString {
    let result = NSMutableAttributedString(attributedString: string)
    let full = NSRange(location: 0, length: result.length)
    let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

    result.enumerateAttribute(.foregroundColor, in: full) { value, range, _ in
      guard result.attribute(.link, at: range.location, effectiveRange: nil) == nil else { return }
      let luminance = (value as? NSColor).flatMap(luminance) ?? (isDark ? 0 : 1)
      if isDark ? luminance < 0.4 : luminance > 0.75 {
        result.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
      }
    }
    if !keepBackgrounds {
      result.removeAttribute(.backgroundColor, range: full)
    }
    return result
  }

  private static func luminance(_ color: NSColor) -> CGFloat? {
    guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
    return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
  }
}

/// Read-only, selectable view for `RichPreview` output.
struct RichTextView: NSViewRepresentable {
  let text: NSAttributedString

  func makeNSView(context: Context) -> NSScrollView {
    // TextKit 1: TextKit 2 cannot lay out tables (NSTextTable).
    let textView = NSTextView(usingTextLayoutManager: false)
    textView.isEditable = false
    textView.isSelectable = true
    textView.isRichText = true
    textView.drawsBackground = false
    textView.textContainerInset = .zero
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.textContainer?.lineFragmentPadding = 0
    textView.textContainer?.widthTracksTextView = true
    textView.textStorage?.setAttributedString(text)

    let scrollView = NSScrollView()
    scrollView.documentView = textView
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.drawsBackground = false
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {}
}
