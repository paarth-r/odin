//
//  AIChatView.swift
//  boringNotch
//
//  Created by Claude Code on 08/23/24.
//

import SwiftUI
import AppKit

struct ChatMessage: Identifiable {
    let id = UUID()
    let text: String
    let isFromUser: Bool
    let timestamp: Date = Date()
}

struct AIChatView: View {
    @EnvironmentObject var vm: BoringViewModel
    @StateObject private var replicateService = ReplicateService.shared
    @State private var messages: [ChatMessage] = []
    @State private var inputText = ""
    @FocusState private var isTextFieldFocused: Bool
    @State private var refreshID = UUID()
    
    var body: some View {
        VStack(spacing: 0) {
            if messages.isEmpty {
                emptyStateView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                messagesView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            
            inputSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
    }
    
    private var chatHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI Chat")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                Text("Claude 3.5 Sonnet")
                    .font(.caption)
                    .fontWeight(.regular)
                    .foregroundColor(Color(white: 0.65))
            }
            Spacer()
            
            Button(action: {
                clearConversation()
            }) {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Clear conversation history")
        }
    }
    
    private func clearConversation() {
        messages.removeAll()
        replicateService.clearConversation()
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 6) {
            Image(systemName: "brain.filled.head.profile")
                .font(.title2)
                .foregroundColor(.blue)
            Text("Ask me anything")
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundColor(.white)
            Text("I'll remember our conversation")
                .font(.caption)
                .foregroundColor(Color(white: 0.65))
        }
    }
    
    private var messagesView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 8) {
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
                .padding(.vertical, 8)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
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
                TextField("", text: $inputText)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .foregroundColor(.white)
                    .focused($isTextFieldFocused)
                    .frame(minHeight: 20)
                    .contentShape(Rectangle())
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
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.15))
            .cornerRadius(18)
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(Color.white.opacity(0.3), lineWidth: 1)
            )
            
            Button(action: {
                sendMessage()
                self.disableWindowFocus()
            }) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(inputText.isEmpty || replicateService.isLoading ? Color.gray.opacity(0.3) : Color.blue)
                    .clipShape(Circle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(inputText.isEmpty || replicateService.isLoading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.4))
        .cornerRadius(20)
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
        
        let messageToSend = inputText
        inputText = ""
        
        Task {
            do {
                let response = try await replicateService.sendMessage(messageToSend)
                print("Full AI Response: \(response)")
                print("Response length: \(response.count) characters")
                
                await MainActor.run {
                    let aiMessage = ChatMessage(text: response, isFromUser: false)
                    messages.append(aiMessage)
                    refreshID = UUID() // Force UI refresh
                    print("Added message to array. Current message count: \(messages.count)")
                    print("Added message text: \(aiMessage.text)")
                }
            } catch {
                await MainActor.run {
                    let errorMessage = ChatMessage(
                        text: "Sorry, I encountered an error: \(error.localizedDescription)", 
                        isFromUser: false
                    )
                    messages.append(errorMessage)
                    print("Added error message to array. Current message count: \(messages.count)")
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
                Spacer(minLength: 10)
            }
            
            VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: 4) {
                Text(message.text)
                    .font(.caption)
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        message.isFromUser 
                            ? Color.blue.opacity(0.8)
                            : Color.gray.opacity(0.4)
                    )
                    .cornerRadius(16)
                    .multilineTextAlignment(message.isFromUser ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: message.isFromUser ? 250 : 280, alignment: message.isFromUser ? .trailing : .leading)
                    .onTapGesture {
                        copyToClipboard(message.text)
                    }
                
                if showingCopyConfirmation {
                    Text("Copied!")
                        .font(.system(size: 9))
                        .foregroundColor(.green)
                        .opacity(0.8)
                }
            }
            
            if !message.isFromUser {
                Spacer(minLength: 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isFromUser ? .trailing : .leading)
        .onAppear {
            print("Displaying message bubble with text: \(message.text)")
            print("Message length: \(message.text.count)")
        }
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
    AIChatView()
        .frame(width: 215, height: 130)
        .background(.black)
        .environmentObject(BoringViewModel())
}