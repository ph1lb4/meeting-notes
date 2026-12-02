import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Saves a meeting as Markdown, Word or PDF, or prints it. The document text comes from `MeetingDocument`.
@MainActor
enum DocumentExport {
    enum ExportError: LocalizedError {
        case render
        var errorDescription: String? { "Could not build the document." }
    }

    /// Loads summary.md off the main thread and builds the Markdown document.
    static func markdown(for meeting: Meeting, content: MeetingDocument.Content) async -> String {
        var summary: String?
        if meeting.hasSummary, content != .transcript {
            let url = MeetingStore.folder(for: meeting).appendingPathComponent(MeetingStore.summaryName)
            summary = await Task.detached { try? String(contentsOf: url, encoding: .utf8) }.value
        }
        return MeetingDocument.markdown(for: meeting, summary: summary, content: content)
    }

    static func save(_ meeting: Meeting, as format: MeetingDocument.Format, content: MeetingDocument.Content,
                     onError: @escaping (String) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = MeetingDocument.fileName(for: meeting) + "." + format.fileExtension
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .data]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let md = await markdown(for: meeting, content: content)
                    try write(md, title: meeting.title, format: format, to: url)
                } catch {
                    onError("Could not save \"\(url.lastPathComponent)\": \(error.localizedDescription)")
                }
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            panel.begin(completionHandler: handler)
        }
    }

    static func print(_ meeting: Meeting, content: MeetingDocument.Content, onError: @escaping (String) -> Void) {
        Task { @MainActor in
            let md = await markdown(for: meeting, content: content)
            guard let text = attributed(md, title: meeting.title) else {
                onError(ExportError.render.localizedDescription)
                return
            }
            let op = printOperation(text, info: printInfo())
            op.jobTitle = meeting.title
            if let window = NSApp.keyWindow {
                op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            } else {
                op.run()
            }
        }
    }

    // MARK: - Writing

    static func write(_ markdown: String, title: String, format: MeetingDocument.Format, to url: URL) throws {
        switch format {
        case .markdown:
            try markdown.write(to: url, atomically: true, encoding: .utf8)
        case .word:
            guard let text = attributed(markdown, title: title) else { throw ExportError.render }
            let data = try text.data(from: NSRange(location: 0, length: text.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML,
                                                          .title: title])
            try data.write(to: url, options: .atomic)
        case .pdf:
            guard let text = attributed(markdown, title: title) else { throw ExportError.render }
            let info = printInfo()
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
            let op = printOperation(text, info: info)
            op.jobTitle = title
            op.showsPrintPanel = false
            op.showsProgressPanel = false
            guard op.run() else { throw ExportError.render }
        }
    }

    private static func attributed(_ markdown: String, title: String) -> NSAttributedString? {
        let html = MeetingDocument.html(fromMarkdown: markdown, title: title)
        return NSAttributedString(html: Data(html.utf8),
                                  options: [.documentType: NSAttributedString.DocumentType.html,
                                            .characterEncoding: String.Encoding.utf8.rawValue],
                                  documentAttributes: nil)
    }

    private static func printInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.topMargin = 54
        info.bottomMargin = 54
        info.leftMargin = 54
        info.rightMargin = 54
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        return info
    }

    /// A text view sized to the printable page width. AppKit splits it into pages.
    private static func printOperation(_ text: NSAttributedString, info: NSPrintInfo) -> NSPrintOperation {
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        // TextKit 1: TextKit 2 draws list markers again on top of the ones the HTML import put into the text.
        let view = NSTextView(usingTextLayoutManager: false)
        view.frame = NSRect(x: 0, y: 0, width: width, height: 1)
        view.isEditable = false
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        view.maxSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        view.textStorage?.setAttributedString(text)
        view.sizeToFit()
        return NSPrintOperation(view: view, printInfo: info)
    }
}

/// Header menu: pick what to include, then save as Markdown, Word or PDF, or print.
struct DocumentExportMenu: View {
    @Environment(AppState.self) private var state
    let meeting: Meeting
    @AppStorage("documentExportContent") private var content: MeetingDocument.Content = .all

    var body: some View {
        Menu {
            Picker("Include", selection: $content) {
                ForEach(MeetingDocument.Content.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
            Divider()
            ForEach(MeetingDocument.Format.allCases) { format in
                Button("Save as \(format.label)…") {
                    DocumentExport.save(meeting, as: format, content: content, onError: report)
                }
            }
            Divider()
            Button("Print…") { DocumentExport.print(meeting, content: content, onError: report) }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Save this meeting as Markdown, Word or PDF, or print it")
    }

    private func report(_ message: String) {
        state.errorMessage = message
    }
}
