import Foundation
import SwiftUI

// MARK: - History

/// Pages visited in the browser, kept locally so the address bar can offer
/// them back. Never leaves the machine.
@MainActor
final class BrowserHistory {
    static let shared = BrowserHistory()

    struct Entry: Codable {
        var url: String
        var title: String
        var visits: Int
        var lastVisit: Date
    }

    private static let key = "browser.history"
    private static let limit = 400

    private(set) var entries: [Entry] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = saved
        }
    }

    func record(url: URL, title: String) {
        guard let scheme = url.scheme, scheme == "http" || scheme == "https" else { return }
        let address = url.absoluteString
        // Search result pages are noise; the query comes back as a suggestion.
        guard !address.hasPrefix(BrowserAddress.searchTemplate) else { return }

        if let index = entries.firstIndex(where: { $0.url == address }) {
            entries[index].visits += 1
            entries[index].lastVisit = Date()
            if !title.isEmpty { entries[index].title = title }
        } else {
            entries.append(Entry(url: address, title: title, visits: 1, lastVisit: Date()))
        }

        if entries.count > Self.limit {
            entries.sort { $0.lastVisit > $1.lastVisit }
            entries.removeLast(entries.count - Self.limit)
        }
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// Best matches for what has been typed: sites whose address starts with
    /// it first, then anything containing it, most visited first.
    func matches(for query: String, limit: Int) -> [Entry] {
        let needle = query.lowercased()
        guard !needle.isEmpty else { return [] }

        let scored: [(entry: Entry, score: Int)] = entries.compactMap { entry in
            let address = BrowserAddress.display(URL(string: entry.url)).lowercased()
            if address.hasPrefix(needle) { return (entry, 2) }
            if address.contains(needle) || entry.title.lowercased().contains(needle) { return (entry, 1) }
            return nil
        }
        return scored
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                if $0.entry.visits != $1.entry.visits { return $0.entry.visits > $1.entry.visits }
                return $0.entry.lastVisit > $1.entry.lastVisit
            }
            .prefix(limit)
            .map(\.entry)
    }
}

// MARK: - Suggestions

struct BrowserSuggestion: Identifiable, Equatable {
    enum Kind { case history, search }

    let id: String
    let kind: Kind
    let text: String
    let detail: String?
    /// What gets loaded when the row is chosen.
    let target: String
}

/// Feeds the dropdown under the address bar: local history straight away,
/// search suggestions a moment later once they arrive.
@MainActor
final class BrowserSuggestionModel: ObservableObject {
    @Published private(set) var items: [BrowserSuggestion] = []
    @Published private(set) var selection: Int?

    private var query = ""
    private var fetch: Task<Void, Never>?

    var selected: BrowserSuggestion? {
        guard let selection, items.indices.contains(selection) else { return nil }
        return items[selection]
    }

    func update(for text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        query = trimmed
        fetch?.cancel()
        selection = nil

        guard !trimmed.isEmpty else {
            items = []
            return
        }

        let history = Self.historyItems(for: trimmed)
        // Keep the previous search rows until the new ones land, so the list
        // does not jump on every keystroke.
        items = history + items.filter { $0.kind == .search }

        // A typed address is not a search query; do not send it anywhere.
        guard !trimmed.contains("://"), !trimmed.contains("/") else {
            items = history
            return
        }

        fetch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            let phrases = await Self.searchPhrases(for: trimmed)
            guard !Task.isCancelled, let self, self.query == trimmed else { return }
            let known = Set(history.map { $0.text.lowercased() })
            let searches = phrases
                .filter { !known.contains($0.lowercased()) }
                .prefix(5)
                .map { BrowserSuggestion(id: "search:\($0)", kind: .search, text: $0, detail: nil, target: $0) }
            self.items = history + searches
        }
    }

    func clear() {
        fetch?.cancel()
        query = ""
        items = []
        selection = nil
    }

    /// Arrow keys: wraps through the rows and back out to "nothing selected",
    /// which means "use what I typed".
    func move(_ offset: Int) {
        guard !items.isEmpty else { return }
        switch (selection, offset) {
        case (nil, let step) where step > 0: selection = 0
        case (nil, _): selection = items.count - 1
        case (let current?, let step):
            let next = current + step
            selection = items.indices.contains(next) ? next : nil
        }
    }

    private static func historyItems(for query: String) -> [BrowserSuggestion] {
        BrowserHistory.shared.matches(for: query, limit: 3).map { entry in
            let address = BrowserAddress.display(URL(string: entry.url))
            return BrowserSuggestion(
                id: "history:\(entry.url)",
                kind: .history,
                text: entry.title.isEmpty ? address : entry.title,
                detail: entry.title.isEmpty ? nil : address,
                target: entry.url
            )
        }
    }

    /// Google's suggestion endpoint answers `["query", ["one", "two", ...]]`.
    private static func searchPhrases(for query: String) async -> [String] {
        var components = URLComponents(string: "https://suggestqueries.google.com/complete/search")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "firefox"),
            URLQueryItem(name: "ie", value: "utf-8"),
            URLQueryItem(name: "oe", value: "utf-8"),
            URLQueryItem(name: "q", value: query),
        ]
        guard let url = components?.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4

        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [Any],
              payload.count > 1,
              let phrases = payload[1] as? [String]
        else { return [] }
        return phrases
    }
}

// MARK: - Dropdown

struct BrowserSuggestionList: View {
    @ObservedObject var model: BrowserSuggestionModel
    let onChoose: (BrowserSuggestion) -> Void

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                BrowserSuggestionRow(item: item, isSelected: model.selection == index) {
                    onChoose(item)
                }
            }
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
    }
}

struct BrowserSuggestionRow: View {
    let item: BrowserSuggestion
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.kind == .history ? "clock" : "magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 14)

            Text(item.text)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)

            if let detail = item.detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.14 : (isHovering ? 0.07 : 0)))
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { isHovering = $0 }
    }
}
