import SwiftUI
import AppKit

// MARK: - Block model

/// Assistant replies arrive as markdown. Rather than dumping the raw text, it's
/// split into blocks so tables, code, lists and rules can each render natively.
enum MarkdownBlock: Identifiable {
    case paragraph(AttributedString)
    case heading(AttributedString, level: Int)
    case bullet([AttributedString], ordered: Bool)
    case quote(AttributedString)
    case code(String, language: String?)
    case table(header: [AttributedString], rows: [[AttributedString]])
    case rule

    var id: String {
        switch self {
        case .paragraph(let s): return "p-\(s.description.hashValue)"
        case .heading(let s, let l): return "h\(l)-\(s.description.hashValue)"
        case .bullet(let items, let o): return "l\(o)-\(items.map(\.description).joined().hashValue)"
        case .quote(let s): return "q-\(s.description.hashValue)"
        case .code(let s, _): return "c-\(s.hashValue)"
        case .table(let h, let r): return "t-\(h.map(\.description).joined().hashValue)-\(r.count)"
        case .rule: return "hr-\(UUID().uuidString)"
        }
    }
}

// MARK: - Parser

enum ChatMarkdown {
    /// Inline styling (bold, italic, code spans, links, strikethrough) is handled
    /// by Foundation's markdown parser; this only splits the block structure it
    /// doesn't handle — fenced code, tables, lists, quotes and rules.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let parsed = try? AttributedString(markdown: text, options: options) {
            return parsed
        }
        return AttributedString(text)
    }

    static func parse(_ markdown: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0
        var paragraph: [String] = []

        func flushParagraph() {
            let joined = paragraph.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !joined.isEmpty { blocks.append(.paragraph(inline(joined))) }
            paragraph.removeAll()
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                index += 1
                while index < lines.count,
                      !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[index])
                    index += 1
                }
                index += 1  // consume closing fence
                blocks.append(.code(body.joined(separator: "\n"), language: language.isEmpty ? nil : language))
                continue
            }

            // Table: a header row followed by a |---|---| separator
            if trimmed.hasPrefix("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) {
                flushParagraph()
                let header = splitRow(trimmed)
                var rows: [[AttributedString]] = []
                index += 2
                while index < lines.count,
                      lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(splitRow(lines[index].trimmingCharacters(in: .whitespaces)))
                    index += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                blocks.append(.rule)
                index += 1
                continue
            }

            // Heading
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                if hashes <= 6, trimmed.dropFirst(hashes).hasPrefix(" ") {
                    flushParagraph()
                    let body = String(trimmed.dropFirst(hashes)).trimmingCharacters(in: .whitespaces)
                    blocks.append(.heading(inline(body), level: hashes))
                    index += 1
                    continue
                }
            }

            // Block quote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var body: [String] = []
                while index < lines.count,
                      lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    body.append(lines[index].trimmingCharacters(in: .whitespaces)
                        .dropFirst().trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.quote(inline(body.joined(separator: " "))))
                continue
            }

            // Lists
            if let (isOrdered, _) = listMarker(trimmed) {
                flushParagraph()
                var items: [AttributedString] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard let (ordered, content) = listMarker(candidate), ordered == isOrdered else { break }
                    items.append(inline(content))
                    index += 1
                }
                blocks.append(.bullet(items, ordered: isOrdered))
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
            } else {
                paragraph.append(trimmed)
            }
            index += 1
        }

        flushParagraph()
        return blocks
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("|") else { return false }
        let cells = t.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " }
        }
    }

    private static func splitRow(_ line: String) -> [AttributedString] {
        var t = line
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }

        // Split on unescaped pipes only. A cell may legitimately contain a
        // pipe (e.g. `/effort [low|medium|high]`), written as \| per markdown;
        // naively splitting on every | shreds the row into extra columns.
        var cells: [String] = []
        var current = ""
        var escaped = false
        for character in t {
            if escaped {
                // Keep the backslash for anything that isn't an escaped pipe,
                // so paths and code spans survive intact.
                current.append(character == "|" ? "|" : "\\\(character)")
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current)

        return cells.map { inline($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Escapes a value so it is safe to drop into a markdown table cell.
    static func escapingTableCell(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|")
    }

    /// Returns (isOrdered, content) when the line starts a list item.
    private static func listMarker(_ line: String) -> (Bool, String)? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return (false, String(line.dropFirst(marker.count)))
        }
        // "1. " / "12) "
        let digits = line.prefix(while: \.isNumber)
        if !digits.isEmpty {
            let rest = line.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return (true, String(rest.dropFirst(2)))
            }
        }
        return nil
    }
}

// MARK: - View

/// Renders parsed markdown. Sized for the notch: compact type, tight spacing,
/// and anything that can overflow scrolls horizontally rather than forcing the
/// panel wider.
struct ChatMarkdownView: View {
    let markdown: String
    var textColor: Color = .white

    private var blocks: [MarkdownBlock] { ChatMarkdown.parse(markdown) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(blocks) { block in
                switch block {
                case .paragraph(let text):
                    Text(text)
                        .font(.system(size: 11))
                        .foregroundStyle(textColor)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                case .heading(let text, let level):
                    Text(text)
                        .font(.system(size: level <= 1 ? 15 : level == 2 ? 13 : 12, weight: .semibold))
                        .foregroundStyle(textColor)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)

                case .bullet(let items, let ordered):
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(ordered ? "\(index + 1)." : "•")
                                    .font(.system(size: 11, weight: ordered ? .medium : .bold))
                                    .foregroundStyle(textColor.opacity(0.55))
                                    .frame(minWidth: ordered ? 16 : 8, alignment: .trailing)
                                Text(item)
                                    .font(.system(size: 11))
                                    .foregroundStyle(textColor)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                case .quote(let text):
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(textColor.opacity(0.3))
                            .frame(width: 2)
                        Text(text)
                            .font(.system(size: 11))
                            .foregroundStyle(textColor.opacity(0.8))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                case .code(let source, let language):
                    CodeBlockView(source: source, language: language)

                case .table(let header, let rows):
                    MarkdownTableView(header: header, rows: rows, textColor: textColor)

                case .rule:
                    Rectangle()
                        .fill(textColor.opacity(0.15))
                        .frame(height: 1)
                        .padding(.vertical, 2)
                }
            }
        }
    }
}

// MARK: - Code block

struct CodeBlockView: View {
    let source: String
    let language: String?
    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(language?.uppercased() ?? "CODE")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(source, forType: .string)
                    didCopy = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { didCopy = false }
                } label: {
                    Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Copy code")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)

            Divider().opacity(0.25)

            // Code shouldn't reflow, so it scrolls sideways instead of wrapping
            // or forcing the notch wider.
            ScrollView(.horizontal, showsIndicators: false) {
                Text(source)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
    }
}

// MARK: - Table

struct MarkdownTableView: View {
    let header: [AttributedString]
    let rows: [[AttributedString]]
    var textColor: Color = .white

    private var columnCount: Int {
        max(header.count, rows.map(\.count).max() ?? 0)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(0..<columnCount, id: \.self) { column in
                        cell(column < header.count ? header[column] : AttributedString(""),
                             weight: .semibold)
                    }
                }
                .background(Color.white.opacity(0.09))

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    Divider().opacity(0.18).gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(0..<columnCount, id: \.self) { column in
                            cell(column < row.count ? row[column] : AttributedString(""),
                                 weight: .regular)
                        }
                    }
                    .background(rowIndex.isMultiple(of: 2) ? Color.clear : Color.white.opacity(0.035))
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.vertical, 2)
        }
    }

    private func cell(_ text: AttributedString, weight: Font.Weight) -> some View {
        Text(text)
            .font(.system(size: 10, weight: weight))
            .foregroundStyle(weight == .semibold ? textColor : textColor.opacity(0.92))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(minWidth: 54, alignment: .leading)
    }
}
