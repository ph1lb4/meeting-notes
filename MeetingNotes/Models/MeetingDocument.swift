import Foundation

/// Builds a full meeting document (summary, notes, transcript) for saving as Markdown, Word or PDF and for printing.
/// Pure, so it is unit tested. AppKit does the file and print work in `DocumentExport`.
enum MeetingDocument {
    enum Content: String, CaseIterable, Identifiable {
        case all, summary, transcript
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "Summary and Transcript"
            case .summary: return "Summary Only"
            case .transcript: return "Transcript Only"
            }
        }
    }

    enum Format: String, CaseIterable, Identifiable {
        case markdown, word, pdf
        var id: String { rawValue }
        var fileExtension: String {
            switch self {
            case .markdown: return "md"
            case .word: return "docx"
            case .pdf: return "pdf"
            }
        }
        var label: String {
            switch self {
            case .markdown: return "Markdown"
            case .word: return "Word"
            case .pdf: return "PDF"
            }
        }
    }

    static func markdown(for meeting: Meeting, summary: String?, content: Content) -> String {
        var parts = ["# \(meeting.title)", MarkdownExporter.header(for: meeting)]
        let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if content != .transcript, !summary.isEmpty {
            parts.append(summary)
        }
        if !meeting.notes.isEmpty {
            parts.append("## My notes\n\n" + MarkdownExporter.notes(for: meeting))
        }
        if content != .summary, !meeting.segments.isEmpty {
            parts.append("## Transcript\n\n" + MarkdownExporter.transcriptBody(for: meeting))
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// File name without extension. Strips characters that Finder or other systems do not like.
    static func fileName(for meeting: Meeting) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let title = meeting.title.components(separatedBy: bad).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let date = f.string(from: meeting.createdAt)
        return title.isEmpty ? date : "\(date) \(title)"
    }

    // MARK: - HTML

    /// Renders the Markdown subset the app writes (headings, bullets, to-dos, bold, italic, links) as styled HTML.
    static func html(fromMarkdown markdown: String, title: String) -> String {
        var body: [String] = []
        var openLists = 0

        func closeLists(to depth: Int) {
            while openLists > depth {
                body.append("</ul>")
                openLists -= 1
            }
        }

        for raw in markdown.components(separatedBy: .newlines) {
            let indent = raw.prefix { $0 == " " }.count / 2
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            // To-dos are checkbox lines, not bullets, so they do not show a dot and a box.
            if line.hasPrefix("- [ ] ") || line.lowercased().hasPrefix("- [x] ") {
                closeLists(to: 0)
                let box = line.hasPrefix("- [ ] ") ? "&#9744;" : "&#9745;"
                body.append("<p class=\"todo\">\(box) \(inline(String(line.dropFirst(6))))</p>")
                continue
            }

            var item: String?
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                item = inline(String(line.dropFirst(2)))
            }

            if let item {
                let depth = indent + 1
                while openLists < depth {
                    body.append("<ul>")
                    openLists += 1
                }
                closeLists(to: depth)
                body.append("<li>\(item)</li>")
                continue
            }

            closeLists(to: 0)
            if let level = (1...3).first(where: { line.hasPrefix(String(repeating: "#", count: $0) + " ") }) {
                body.append("<h\(level)>\(inline(String(line.dropFirst(level + 1))))</h\(level)>")
            } else {
                // Markdown hard line breaks ("  " at the end) are already trimmed away; each line is its own paragraph.
                body.append("<p>\(inline(line))</p>")
            }
        }
        closeLists(to: 0)

        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(escape(title))</title>
        <style>
        body { font-family: -apple-system, "Helvetica Neue", Helvetica, Arial, sans-serif; font-size: 11pt; line-height: 1.4; color: #111; }
        h1 { font-size: 20pt; margin: 0 0 8pt 0; }
        h2 { font-size: 14pt; margin: 16pt 0 6pt 0; }
        h3 { font-size: 12pt; margin: 12pt 0 4pt 0; }
        p { margin: 0 0 6pt 0; }
        ul { margin: 0 0 6pt 0; padding-left: 18pt; }
        li { margin: 0 0 3pt 0; }
        p.todo { margin: 0 0 4pt 4pt; }
        a { color: #0a58ca; }
        </style></head>
        <body>
        \(body.joined(separator: "\n"))
        </body></html>
        """
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Inline Markdown to HTML: escapes first, then bold, italic and http(s) links.
    static func inline(_ text: String) -> String {
        var s = escape(text)
        s = s.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, with: "<i>$1</i>", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\((https?://[^\s)]+)\)"#, with: "<a href=\"$2\">$1</a>", options: .regularExpression)
        return s
    }
}
