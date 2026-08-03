import SwiftUI
import AppKit

struct ChatMessage: Identifiable, Codable {
    /// Locally-generated output (slash command results) is rendered differently
    /// from model output and is never sent back as conversation context.
    enum Kind: String, Codable {
        case user
        case assistant
        case error
        case note
    }

    let id: UUID
    let text: String
    let timestamp: Date
    let kind: Kind
    /// In-memory only — image bytes are never written to the persisted
    /// transcript, so they show for the session but not after a restart.
    var attachments: [ChatAttachment] = []
    /// Set on `/usage` notes so they render as a card instead of a plain table.
    var usage: TokenUsage?
    var rateLimits: RateLimitSnapshot?

    var isFromUser: Bool { kind == .user }
    var isError: Bool { kind == .error }
    var isNote: Bool { kind == .note }
    /// Only real conversation turns are replayed to the model.
    var isConversational: Bool { kind == .user || kind == .assistant }

    init(text: String, isFromUser: Bool, isError: Bool = false) {
        self.init(text: text, kind: isError ? .error : (isFromUser ? .user : .assistant))
    }

    init(text: String, kind: Kind, attachments: [ChatAttachment] = [],
         usage: TokenUsage? = nil, rateLimits: RateLimitSnapshot? = nil) {
        self.id = UUID()
        self.text = text
        self.timestamp = Date()
        self.kind = kind
        self.attachments = attachments
        self.usage = usage
        self.rateLimits = rateLimits
    }

    // Decoded leniently: persisted transcripts written before `kind` existed
    // only have `isFromUser`/`isError`, and synthesized Decodable would throw on
    // the missing key and silently drop the user's whole history.
    private enum CodingKeys: String, CodingKey {
        case id, text, timestamp, kind, isFromUser, isError
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(text, forKey: .text)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(kind, forKey: .kind)
        // Written for forwards/backwards compatibility with the older shape.
        try container.encode(isFromUser, forKey: .isFromUser)
        try container.encode(isError, forKey: .isError)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        text = (try? container.decode(String.self, forKey: .text)) ?? ""
        timestamp = (try? container.decode(Date.self, forKey: .timestamp)) ?? Date()
        if let kind = try? container.decode(Kind.self, forKey: .kind) {
            self.kind = kind
        } else {
            let fromUser = (try? container.decode(Bool.self, forKey: .isFromUser)) ?? false
            let error = (try? container.decode(Bool.self, forKey: .isError)) ?? false
            self.kind = error ? .error : (fromUser ? .user : .assistant)
        }
    }
}

// MARK: - Chat

struct NotchChatView: View {
    @EnvironmentObject var vm: BoringViewModel
    @StateObject private var service = AIChatService.shared

    @State private var inputText = ""
    @State private var showSettings = false
    @State private var hostWindow: NSWindow?
    @State private var inputHeight: CGFloat = 16
    @State private var focusTrigger = 0
    @FocusState private var isTextFieldFocused: Bool

    private var isConfigured: Bool {
        _ = service.configurationRevision
        return AISettings.isConfigured
    }

    var body: some View {
        VStack(spacing: 0) {
            if isConfigured {
                header
                Divider().opacity(0.35)

                Group {
                    if showSettings {
                        // Inline rather than a .popover: a popover opens its own
                        // window, which takes key status away from the notch
                        // panel and makes the notch collapse mid-edit.
                        settingsPanel
                    } else if service.messages.isEmpty {
                        emptyState
                    } else {
                        transcript
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !showSettings {
                    Divider().opacity(0.35)
                    commandSuggestions
                    attachmentTray
                    composer
                }
            } else {
                AIProviderSetupView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The notch is a non-activating panel, so it only accepts key status
        // while allowKeyWindow is set. Without this, clicking text or a control
        // lands in a window that can't take focus and appears to do nothing.
        // simultaneousGesture so it doesn't swallow taps meant for children.
        .simultaneousGesture(TapGesture().onEnded { enableWindowFocus() })
        .background(WindowAccessor(window: $hostWindow))
        .onAppear { focusInput() }
        // Coming back from the settings panel should land in the input too.
        .onChange(of: showSettings) { _, isShowing in
            if !isShowing { focusInput() }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Text("Chat")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)

            Text(AISettings.activeModel)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            iconButton(showSettings ? "xmark" : "gearshape",
                       help: showSettings ? "Close settings" : "AI provider settings") {
                withAnimation(.easeOut(duration: 0.18)) { showSettings.toggle() }
            }

            iconButton("trash", help: "Clear conversation") { service.clearConversation() }
                .disabled(service.messages.isEmpty || showSettings)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Settings rendered in-place, so focus never leaves the notch window.
    private var settingsPanel: some View {
        ScrollView(.vertical, showsIndicators: false) {
            AIProviderForm(compact: false)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        }
        .scrollContentBackground(.hidden)
    }

    private func iconButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Transcript

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
            Text("Ask me anything")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
            Text(service.supportsImages
                 ? "Paste an image to ask about it  ·  / for commands"
                 : "The last few messages are kept for context")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    ForEach(service.messages) { message in
                        MessageBubble(message: message).id(message.id)
                    }
                    if service.isLoading {
                        TypingIndicator().id(Self.loadingAnchor)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .scrollContentBackground(.hidden)
            .onChange(of: service.messages.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: service.isLoading) { _, _ in
                scrollToBottom(proxy)
            }
            .onAppear {
                // Reopening the notch should land on the newest message, not
                // wherever the restored transcript happens to start.
                if let last = service.messages.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                    // Re-pin after layout settles; a single pass can land short
                    // when bubbles are still measuring their height.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private static let loadingAnchor = "loading"

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.25)) {
            if service.isLoading {
                proxy.scrollTo(Self.loadingAnchor, anchor: .bottom)
            } else if let last = service.messages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    // MARK: Composer

    /// Suggestions shown while the input starts with "/". Anthropic-only
    /// commands stay listed but are visibly marked when the current provider
    /// can't run them, rather than silently hidden.
    @ViewBuilder
    private var commandSuggestions: some View {
        let matches = ChatCommand.matching(inputText)
        let isAnthropic = AISettings.activeFormat == .anthropic
        if !matches.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(matches, id: \.name) { command in
                    let usable = !command.anthropicOnly || isAnthropic
                    Button {
                        inputText = "/\(command.name)" + (command.argumentHint == nil ? "" : " ")
                        focusInput()
                    } label: {
                        HStack(spacing: 8) {
                            Text(command.usage)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(usable ? Color.white : Color.white.opacity(0.4))
                            Text(command.summary)
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if !usable {
                                Text("Anthropic only")
                                    .font(.system(size: 8, weight: .medium))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
        }
    }

    /// Thumbnails of images staged for the next message.
    @ViewBuilder
    private var attachmentTray: some View {
        if !service.pendingAttachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(service.pendingAttachments) { attachment in
                        AttachmentThumbnail(attachment: attachment) {
                            service.removeAttachment(attachment)
                        }
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(height: 52)
            .padding(.bottom, 2)
        }
    }

    /// Attaches an image from the pasteboard. Returns true when consumed, so
    /// the caller can fall back to pasting text.
    private func handlePastedImage(_ pasteboard: NSPasteboard) -> Bool {
        guard service.supportsImages,
              let attachment = ChatImage.attachment(fromPasteboard: pasteboard) else { return false }
        service.attach(attachment)
        return true
    }

    private var composer: some View {
        HStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 6) {
                // Grows to 4 lines then scrolls. Return sends, Shift+Return
                // inserts a newline — see ChatInputField for why this isn't a
                // plain TextField.
                ZStack(alignment: .topLeading) {
                    if inputText.isEmpty {
                        Text("Message")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .allowsHitTesting(false)
                    }
                    ChatInputField(
                        text: $inputText,
                        height: $inputHeight,
                        focusTrigger: focusTrigger,
                        onSend: sendMessage,
                        onPasteImage: handlePastedImage
                    )
                    .frame(height: inputHeight)
                }

                Button {
                    if !handlePastedImage(NSPasteboard.general),
                       let string = NSPasteboard.general.string(forType: .string) {
                        inputText = string
                    }
                    focusInput()
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Paste from clipboard")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            // Fixed radius rather than a Capsule: a capsule's radius scales
            // with height, so once the field grows past one line the curve eats
            // into the text. At single-line height this still reads as a pill.
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onTapGesture { focusInput() }

            Button(action: sendMessage) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(canSend ? Color.black : Color.white.opacity(0.4))
                    .frame(width: 26, height: 26)
                    .background(
                        Circle().fill(canSend ? Color.white : Color.white.opacity(0.12))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .animation(.easeOut(duration: 0.15), value: canSend)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !service.isLoading
    }

    private func sendMessage() {
        guard canSend else { return }
        let text = inputText
        inputText = ""
        disableWindowFocus()
        isTextFieldFocused = false
        Task { await service.send(text) }
    }

    // MARK: Window focus

    /// Claims key status for this panel, then moves the caret into the input.
    private func focusInput() {
        enableWindowFocus()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            enableWindowFocus()
            focusTrigger += 1
        }
    }

    /// Must be the panel this view actually lives in. Looking it up with
    /// `NSApp.windows.first(where: { $0 is BoringNotchWindow })` broke "show on
    /// all displays": with one panel per screen it always returned the first
    /// one, so clicking chat on a second display focused the built-in display's
    /// panel and the text field there stayed unclickable.
    private var notchWindow: BoringNotchWindow? { hostWindow as? BoringNotchWindow }

    private func enableWindowFocus() {
        guard let window = notchWindow else { return }
        window.enableKeyWindow()
        window.makeKey()
        window.makeFirstResponder(nil)
    }

    private func disableWindowFocus() {
        notchWindow?.disableKeyWindow()
    }
}

// MARK: - Usage card

/// `/usage` output with bars instead of a bare table.
///
/// The composition bar shows how the turn's tokens split; the output bar shows
/// how close the reply came to the `max_tokens` ceiling, which is the number
/// that actually predicts truncation.
struct UsageCard: View {
    let usage: TokenUsage
    var rateLimits: RateLimitSnapshot?

    private var segments: [(label: String, value: Int, opacity: Double)] {
        [
            ("Input", usage.inputTokens, 0.38),
            ("Cache read", usage.cacheReadTokens, 0.22),
            ("Cache write", usage.cacheCreationTokens, 0.30),
            ("Output", usage.outputTokens, 0.95),
        ].filter { $0.1 > 0 }
    }

    private var total: Int { segments.reduce(0) { $0 + $1.value } }
    private var outputFraction: Double {
        min(1, Double(usage.outputTokens) / Double(max(1, AIChatService.maxOutputTokens)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(usage.model)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)

            // Composition
            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    ForEach(segments, id: \.label) { segment in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Color.white.opacity(segment.opacity))
                            .frame(width: max(2, geo.size.width * CGFloat(segment.value) / CGFloat(max(1, total))))
                    }
                }
            }
            .frame(height: 6)

            VStack(spacing: 3) {
                ForEach(segments, id: \.label) { segment in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.white.opacity(segment.opacity))
                            .frame(width: 7, height: 7)
                        Text(segment.label)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text("\(segment.value)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white)
                    }
                }
                Divider().opacity(0.2).padding(.vertical, 1)
                HStack(spacing: 6) {
                    Text("Total")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white)
                    Spacer(minLength: 8)
                    Text("\(total)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white)
                }
            }

            // Output vs the max_tokens ceiling — the truncation risk indicator.
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Output budget")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("\(usage.outputTokens) / \(AIChatService.maxOutputTokens)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(outputFraction > 0.9 ? Color.orange.opacity(0.9) : Color.white.opacity(0.75))
                            .frame(width: max(2, geo.size.width * outputFraction))
                    }
                }
                .frame(height: 4)
            }

            // Per-minute API rate limits for this key, straight from the
            // response headers. Not the same thing as claude.ai plan usage.
            if let limits = rateLimits, !limits.isEmpty {
                Divider().opacity(0.2)
                VStack(alignment: .leading, spacing: 6) {
                    Text("RATE LIMITS")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    limitRow("Requests", limits.requests)
                    limitRow("Input tokens", limits.inputTokens)
                    limitRow("Output tokens", limits.outputTokens)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: 260, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
    }

    /// One rate-limit bucket. Omitted entirely when the header wasn't sent,
    /// rather than drawn as a misleading empty bar.
    @ViewBuilder
    private func limitRow(_ label: String, _ bucket: RateLimitBucket?) -> some View {
        if let bucket {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(label)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("\(bucket.percent)%")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(bucket.fraction > 0.8 ? .orange : .white)
                    if let reset = bucket.resetDescription {
                        Text("· \(reset)")
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(bucket.fraction > 0.8 ? Color.orange.opacity(0.9) : Color.white.opacity(0.6))
                            .frame(width: max(bucket.fraction > 0 ? 2 : 0, geo.size.width * bucket.fraction))
                    }
                }
                .frame(height: 3)
            }
        }
    }
}

// MARK: - Attachment views

/// Staged-image chip with a remove button.
struct AttachmentThumbnail: View {
    let attachment: ChatAttachment
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image = ChatImage.nsImage(from: attachment) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.white.opacity(0.15), lineWidth: 1)
            )

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.75))
            }
            .buttonStyle(.plain)
            .offset(x: 5, y: -5)
            .help("Remove image")
        }
        .padding(.top, 5)
        .padding(.trailing, 5)
    }
}

/// Images shown inside a sent message bubble.
struct MessageAttachments: View {
    let attachments: [ChatAttachment]

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ForEach(attachments) { attachment in
                if let image = ChatImage.nsImage(from: attachment) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 220, maxHeight: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }
}

// MARK: - Chat input

/// An NSTextView-backed input, because SwiftUI's TextField can't cleanly split
/// Return from Shift+Return: the field editor treats Shift+Return as "extend
/// selection", so layering .onKeyPress on top of it selects text instead of
/// inserting a line break. Owning the text view makes the rule explicit —
/// Return sends, Shift+Return inserts a newline.
struct ChatInputField: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    /// Bump to move keyboard focus into the field. A counter rather than a Bool
    /// so repeat focus requests (reopening the notch) still fire.
    var focusTrigger: Int = 0
    var maxLines: Int = 4
    var onSend: () -> Void
    var onPasteImage: (NSPasteboard) -> Bool = { _ in false }

    private var font: NSFont { .systemFont(ofSize: 11) }
    private var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) }
    private var verticalPadding: CGFloat { 4 }

    var minHeight: CGFloat { lineHeight + verticalPadding }
    var maxHeight: CGFloat { lineHeight * CGFloat(maxLines) + verticalPadding }

    final class TextView: NSTextView {
        var onSend: (() -> Void)?
        /// Returns true if the paste was consumed as an image attachment.
        var onPasteImage: ((NSPasteboard) -> Bool)?

        override func paste(_ sender: Any?) {
            if onPasteImage?(NSPasteboard.general) == true { return }
            super.paste(sender)
        }

        /// odinv2 is an LSUIElement agent with no main menu, and AppKit routes
        /// ⌘V/⌘C/⌘X/⌘A/⌘Z through the Edit menu's key equivalents. With no menu
        /// there is nothing to dispatch them, so the standard editing shortcuts
        /// never reach the text view — they have to be handled here.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard modifiers == .command || modifiers == [.command, .shift],
                  let key = event.charactersIgnoringModifiers?.lowercased()
            else { return super.performKeyEquivalent(with: event) }

            switch (key, modifiers.contains(.shift)) {
            case ("v", false): paste(nil); return true
            case ("c", false): copy(nil); return true
            case ("x", false): cut(nil); return true
            case ("a", false): selectAll(nil); return true
            case ("z", false): undoManager?.undo(); return true
            case ("z", true):  undoManager?.redo(); return true
            default: return super.performKeyEquivalent(with: event)
            }
        }

        override func keyDown(with event: NSEvent) {
            // 36 = Return, 76 = keypad Enter.
            if event.keyCode == 36 || event.keyCode == 76 {
                if event.modifierFlags.contains(.shift) {
                    // Inserts a literal newline without firing the field action.
                    insertNewlineIgnoringFieldEditor(self)
                } else {
                    onSend?()
                }
                return
            }
            super.keyDown(with: event)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatInputField
        var lastFocusTrigger = 0
        init(_ parent: ChatInputField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            parent.recalculateHeight(textView)
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .allowed

        let textView = TextView()
        textView.delegate = context.coordinator
        textView.onSend = onSend
        textView.onPasteImage = onPasteImage
        textView.font = font
        textView.string = text
        textView.drawsBackground = false
        textView.textColor = .white
        textView.insertionPointColor = .white
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        // Multi-line paste lands as-is; nothing here reflows or strips it.
        textView.textContainerInset = NSSize(width: 0, height: verticalPadding / 2)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        scrollView.documentView = textView
        DispatchQueue.main.async { recalculateHeight(textView) }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? TextView else { return }
        context.coordinator.parent = self
        textView.onSend = onSend
        textView.onPasteImage = onPasteImage
        if textView.string != text {
            textView.string = text
            recalculateHeight(textView)
        }
        if focusTrigger != context.coordinator.lastFocusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            // Deferred: the panel has to be key before it can hand out first
            // responder, and enableKeyWindow()/makeKey() run just ahead of this.
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    /// Grows with the content up to `maxLines`, then stops and lets it scroll.
    fileprivate func recalculateHeight(_ textView: NSTextView) {
        guard let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container).height
        let target = min(max(used + verticalPadding, minHeight), maxHeight)
        if abs(height - target) > 0.5 {
            DispatchQueue.main.async { height = target }
        }
    }
}

// MARK: - Window access

/// Reports the NSWindow this view is actually hosted in. Needed because with
/// "show on all displays" there is one notch panel per screen, so looking one up
/// by type from NSApp.windows returns the wrong display's panel.
struct WindowAccessor: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { window = view.window }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if window !== nsView.window { window = nsView.window }
        }
    }
}

// MARK: - Message bubble

struct MessageBubble: View {
    let message: ChatMessage
    @State private var isHovering = false
    @State private var didCopy = false

    var body: some View {
        if message.isNote {
            // Local command output: full width, no bubble, so it reads as the
            // app talking rather than the model.
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "terminal")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
                if let usage = message.usage {
                    UsageCard(usage: usage, rateLimits: message.rateLimits)
                } else {
                    ChatMarkdownView(markdown: message.text, textColor: .white.opacity(0.85))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.04))
            )
        } else {
            bubble
        }
    }

    private var bubble: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if message.isFromUser { Spacer(minLength: 40) }

            VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: 6) {
                if !message.attachments.isEmpty {
                    MessageAttachments(attachments: message.attachments)
                }
                // An image-only message has no text; skip the empty line rather
                // than padding out a blank row under the thumbnail.
                if !message.text.isEmpty {
                    if message.isFromUser || message.isError {
                        // The user's own text and error strings are shown
                        // verbatim — markdown would mangle what they typed.
                        Text(message.text)
                            .font(.system(size: 11))
                            .foregroundStyle(message.isError ? Color.red.opacity(0.9) : .white)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ChatMarkdownView(markdown: message.text)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(bubbleFill)
            )
            .frame(maxWidth: message.isFromUser ? 320 : 460,
                   alignment: message.isFromUser ? .trailing : .leading)
            // Double-click the bubble to copy it. Single click is left alone so
            // it can place the caret for text selection.
            .onTapGesture(count: 2) { copy() }

            if isHovering {
                Button(action: copy) {
                    Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Copy message")
                .transition(.opacity)
            }

            if !message.isFromUser { Spacer(minLength: 40) }
        }
        .frame(maxWidth: .infinity, alignment: message.isFromUser ? .trailing : .leading)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering }
        }
    }

    private var bubbleFill: Color {
        if message.isError { return Color.red.opacity(0.18) }
        return message.isFromUser ? Color.white.opacity(0.20) : Color.white.opacity(0.08)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.text, forType: .string)
        didCopy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { didCopy = false }
    }
}

// MARK: - Typing indicator

struct TypingIndicator: View {
    @State private var animating = false

    var body: some View {
        HStack {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Color.white.opacity(0.5))
                        .frame(width: 4, height: 4)
                        .scaleEffect(animating ? 1.0 : 0.5)
                        .animation(
                            .easeInOut(duration: 0.55)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.15),
                            value: animating
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.08))
            )
            Spacer(minLength: 40)
        }
        .onAppear { animating = true }
    }
}

// MARK: - Provider configuration

/// Shown in place of the chat until the selected provider is usable.
struct AIProviderSetupView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "key.fill")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
            Text("Connect an AI provider")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)

            AIProviderForm(compact: true)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(14)
    }
}

/// Provider dropdown plus whichever fields that provider needs. Every field
/// writes straight through to `AISettings`, so there is no save/cancel state to
/// get out of sync.
struct AIProviderForm: View {
    let compact: Bool

    @ObservedObject private var service = AIChatService.shared

    @State private var providerID: String = AISettings.providerID
    @State private var apiKey: String = ""
    @State private var model: String = ""
    @State private var customBaseURL: String = AISettings.customBaseURL
    @State private var customFormat: AIWireFormat = AISettings.customFormat

    private var provider: AIProvider { AIProvider.provider(id: providerID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            labeled("Provider") {
                Picker("", selection: $providerID) {
                    ForEach(AIProvider.all) { provider in
                        Text(provider.name).tag(provider.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .onChange(of: providerID) { _, newValue in
                    AISettings.providerID = newValue
                    reloadFields()
                    service.configurationDidChange()
                }
            }

            if provider.isCustom {
                labeled("Base URL") {
                    TextField("https://your-host/v1", text: $customBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .onChange(of: customBaseURL) { _, newValue in
                            AISettings.customBaseURL = newValue
                            service.configurationDidChange()
                        }
                }

                labeled("API format") {
                    Picker("", selection: $customFormat) {
                        ForEach(AIWireFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .onChange(of: customFormat) { _, newValue in
                        AISettings.customFormat = newValue
                        service.configurationDidChange()
                    }
                }
            }

            labeled("Model") {
                TextField(provider.defaultModel.isEmpty ? "model name" : provider.defaultModel, text: $model)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onChange(of: model) { _, newValue in
                        AISettings.setModel(newValue, for: provider)
                        service.configurationDidChange()
                    }
            }

            labeled(provider.requiresKey ? "API key" : "API key (optional)") {
                SecureField("sk-…", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onChange(of: apiKey) { _, newValue in
                        AISettings.setAPIKey(newValue, for: provider)
                        service.configurationDidChange()
                    }
            }

            HStack(spacing: 10) {
                if let keyURL = provider.keyURL, let url = URL(string: keyURL) {
                    Link("Get an API key", destination: url)
                        .font(.system(size: 10))
                }
                Spacer()
                if AISettings.isConfigured {
                    Label("Ready", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.green)
                        .labelStyle(.titleAndIcon)
                }
            }

            if compact {
                Text("Any endpoint that speaks one of the supported formats works — pick “Enter your own URL…” for self-hosted or unlisted services.")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear(perform: reloadFields)
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            content()
        }
    }

    private func reloadFields() {
        providerID = AISettings.providerID
        apiKey = AISettings.apiKey(for: provider)
        model = AISettings.model(for: provider)
        customBaseURL = AISettings.customBaseURL
        customFormat = AISettings.customFormat
    }
}

#Preview {
    NotchChatView()
        .frame(width: 640, height: 190)
        .background(.black)
        .environmentObject(BoringViewModel())
}
