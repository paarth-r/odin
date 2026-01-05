import SwiftUI
import AppKit

struct ChatMessage: Identifiable, Codable {
    let id: UUID
    let text: String
    let isFromUser: Bool
    let timestamp: Date
    
    init(text: String, isFromUser: Bool) {
        self.id = UUID()
        self.text = text
        self.isFromUser = isFromUser
        self.timestamp = Date()
    }
}

struct NotchChatView: View {
    @EnvironmentObject var vm: BoringViewModel
    @StateObject private var replicateService = ReplicateService.shared
    @State private var messages: [ChatMessage] = []
    @State private var inputText = ""
    @FocusState private var isTextFieldFocused: Bool
    @State private var refreshID = UUID()
    @State private var showAPIKeyInput = false
    @State private var apiKeyInput = ""
    
    var body: some View {
        VStack(spacing: 0) {
            // Show API key setup if no key is set
            if UserDefaults.standard.string(forKey: "replicateAPIKey")?.isEmpty ?? true {
                apiKeySetupView
            } else {
                // Chat header
                chatHeader
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                
                Divider()
                    .background(Color.gray.opacity(0.3))
                
                // Messages or empty state
                if messages.isEmpty {
                    emptyStateView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    messagesView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                
                Divider()
                    .background(Color.gray.opacity(0.3))
                
                // Input section
                inputSection
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .onAppear {
            loadMessages()
            // Enable window focus when chat view appears
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                enableWindowFocus()
            }
        }
    }
    
    // MARK: - Persistence
    
    private func loadMessages() {
        if let data = UserDefaults.standard.data(forKey: "chatMessages"),
           let decoded = try? JSONDecoder().decode([ChatMessage].self, from: data) {
            messages = decoded
        }
    }
    
    private func saveMessages() {
        if let encoded = try? JSONEncoder().encode(messages) {
            UserDefaults.standard.set(encoded, forKey: "chatMessages")
        }
    }
    
    private var apiKeySetupView: some View {
        VStack(spacing: 10) {
            Image(systemName: "key.fill")
                .font(.system(size: 28))
                .foregroundColor(.gray)
            
            Text("API Key Required")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundColor(.white)
            
            Text("Enter your Replicate API key")
                .font(.system(size: 10))
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
            
            VStack(spacing: 6) {
                SecureField("Replicate API Key", text: $apiKeyInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundColor(.white)
                    .padding(6)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(6)
                    .frame(width: 250, height: 24)
                
                Button(action: {
                    UserDefaults.standard.set(apiKeyInput, forKey: "replicateAPIKey")
                    apiKeyInput = ""
                }) {
                    Text("Save Key")
                        .font(.system(size: 10))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.accentColor)
                        .cornerRadius(6)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(apiKeyInput.isEmpty)
            }
            
            Link("Get API Key", destination: URL(string: "https://replicate.com/account/api-tokens")!)
                .font(.system(size: 9))
                .foregroundColor(.accentColor)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(10)
    }
    
    private var chatHeader: some View {
        HStack {
            HStack(spacing: 4) {
                Text("AI Chat")
                    .font(.system(size: 10))
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                Text("·")
                    .font(.system(size: 8))
                    .foregroundColor(Color(white: 0.5))
                Text("Claude 3.5 Sonnet")
                    .font(.system(size: 8))
                    .fontWeight(.regular)
                    .foregroundColor(Color(white: 0.65))
            }
            Spacer()
            
            Button(action: {
                showAPIKeyInput = true
            }) {
                Image(systemName: "key.fill")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.7))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Update API key")
            .popover(isPresented: $showAPIKeyInput) {
                apiKeyPopover
            }
            
            Button(action: {
                clearConversation()
            }) {
                Image(systemName: "trash")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.7))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Clear conversation history")
        }
    }
    
    private var apiKeyPopover: some View {
        VStack(spacing: 10) {
            Text("API Key Settings")
                .font(.caption)
                .fontWeight(.semibold)
            
            SecureField("Replicate API Key", text: $apiKeyInput)
                .textFieldStyle(.plain)
                .font(.system(size: 10))
                .foregroundColor(.primary)
                .padding(6)
                .background(Color.gray.opacity(0.1))
                .cornerRadius(6)
                .frame(width: 220, height: 24)
            
            HStack(spacing: 8) {
                Button("Cancel") {
                    showAPIKeyInput = false
                    apiKeyInput = UserDefaults.standard.string(forKey: "replicateAPIKey") ?? ""
                }
                .font(.system(size: 10))
                
                Button("Save") {
                    UserDefaults.standard.set(apiKeyInput, forKey: "replicateAPIKey")
                    showAPIKeyInput = false
                }
                .font(.system(size: 10))
                .disabled(apiKeyInput.isEmpty)
            }
        }
        .padding(12)
        .onAppear {
            apiKeyInput = UserDefaults.standard.string(forKey: "replicateAPIKey") ?? ""
        }
    }
    
    private func clearConversation() {
        messages.removeAll()
        replicateService.clearConversation()
        saveMessages()
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 6) {
            Image(systemName: "brain.filled.head.profile")
                .font(.system(size: 24))
                .foregroundColor(.blue)
            Text("Ask me anything")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.white)
            Text("I'll remember our conversation")
                .font(.system(size: 9))
                .foregroundColor(Color(white: 0.65))
        }
    }
    
    private var messagesView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 6) {
                    ForEach(messages) { message in
                        MessageBubble(message: message)
                            .id(message.id)
                    }
                    .id(refreshID)
                    
                    if replicateService.isLoading {
                        LoadingIndicator()
                            .id("loading")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .clipShape(Rectangle())
            .onChange(of: messages.count) { _, _ in
                if let lastMessage = messages.last {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(lastMessage.id, anchor: .bottom)
                    }
                }
            }
            .onChange(of: replicateService.isLoading) { _, newValue in
                if newValue {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo("loading", anchor: .bottom)
                    }
                }
            }
        }
    }
    
    private var inputSection: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                TextField("Type a message...", text: $inputText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                    .focused($isTextFieldFocused)
                    .frame(minHeight: 20)
                    .onSubmit {
                        sendMessage()
                        self.disableWindowFocus()
                        isTextFieldFocused = false
                    }
                    .simultaneousGesture(
                        TapGesture()
                            .onEnded { _ in
                                self.enableWindowFocus()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                    isTextFieldFocused = true
                                }
                            }
                    )
                
                Button(action: {
                    pasteFromClipboard()
                    enableWindowFocus()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        isTextFieldFocused = true
                    }
                }) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.6))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(PlainButtonStyle())
                .help("Paste from clipboard")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.15))
            .cornerRadius(14)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.white.opacity(0.3), lineWidth: 1)
            )
            .onTapGesture {
                self.enableWindowFocus()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    isTextFieldFocused = true
                }
            }
            
            Button(action: {
                sendMessage()
                self.disableWindowFocus()
            }) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
                    .frame(width: 28, height: 28)
                    .background(inputText.isEmpty || replicateService.isLoading ? Color.gray.opacity(0.3) : Color.blue)
                    .clipShape(Circle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(inputText.isEmpty || replicateService.isLoading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.2))
    }
    
    private func pasteFromClipboard() {
        let pasteboard = NSPasteboard.general
        if let string = pasteboard.string(forType: .string) {
            inputText = string
        }
    }
    
    private func enableWindowFocus() {
        if let window = NSApplication.shared.windows.first(where: { $0 is BoringNotchWindow }) as? BoringNotchWindow {
            window.enableKeyWindow()
            window.makeKey()
            window.makeFirstResponder(nil)
        }
    }
    
    private func disableWindowFocus() {
        if let window = NSApplication.shared.windows.first(where: { $0 is BoringNotchWindow }) as? BoringNotchWindow {
            window.disableKeyWindow()
        }
    }
    
    private func sendMessage() {
        guard !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        
        let userMessage = ChatMessage(text: inputText, isFromUser: true)
        messages.append(userMessage)
        saveMessages()
        
        let messageToSend = inputText
        inputText = ""
        
        Task {
            do {
                let response = try await replicateService.sendMessage(messageToSend)
                
                await MainActor.run {
                    let aiMessage = ChatMessage(text: response, isFromUser: false)
                    messages.append(aiMessage)
                    refreshID = UUID() // Force UI refresh
                    saveMessages()
                }
            } catch {
                await MainActor.run {
                    let errorMessage = ChatMessage(
                        text: "Sorry, I encountered an error: \(error.localizedDescription)", 
                        isFromUser: false
                    )
                    messages.append(errorMessage)
                    saveMessages()
                }
            }
        }
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    @State private var showingCopyConfirmation = false
    
    var body: some View {
        HStack {
            if message.isFromUser {
                Spacer(minLength: 100)
            }
            
            VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: 4) {
                Text(message.text)
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        message.isFromUser 
                            ? Color.blue.opacity(0.8)
                            : Color.gray.opacity(0.4)
                    )
                    .cornerRadius(12)
                    .multilineTextAlignment(message.isFromUser ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: message.isFromUser ? 280 : 350, alignment: message.isFromUser ? .trailing : .leading)
                    .onTapGesture {
                        copyToClipboard(message.text)
                    }
                
                if showingCopyConfirmation {
                    Text("Copied!")
                        .font(.system(size: 8))
                        .foregroundColor(.green)
                        .opacity(0.8)
                }
            }
            
            if !message.isFromUser {
                Spacer(minLength: 100)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isFromUser ? .trailing : .leading)
    }
    
    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        
        showingCopyConfirmation = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            showingCopyConfirmation = false
        }
    }
}

struct LoadingIndicator: View {
    @State private var isAnimating = false
    
    var body: some View {
        HStack {
            HStack(spacing: 3) {
                ForEach(0..<3) { index in
                    Circle()
                        .fill(Color.gray.opacity(0.6))
                        .frame(width: 4, height: 4)
                        .opacity(isAnimating ? 0.3 : 0.8)
                        .animation(
                            .easeInOut(duration: 0.6)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.2),
                            value: isAnimating
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.gray.opacity(0.3))
            .cornerRadius(8)
            
            Spacer()
        }
        .onAppear {
            isAnimating = true
        }
    }
}

#Preview {
    NotchChatView()
        .frame(width: 640, height: 190)
        .background(.black)
        .environmentObject(BoringViewModel())
}
