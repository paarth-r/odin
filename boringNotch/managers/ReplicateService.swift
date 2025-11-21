//
//  ReplicateService.swift
//  boringNotch
//
//  Created by Claude Code on 08/23/24.
//

import Foundation

@MainActor
class ReplicateService: ObservableObject {
    static let shared = ReplicateService()
    
    @Published var isLoading = false
    @Published var lastError: String?
    
    private let baseURL = "https://api.replicate.com/v1"
    private let session = URLSession.shared
    private var conversationHistory: [ConversationMessage] = []
    private var maxHistoryCount = 20 // Keep last 20 messages for context
    
    private init() {
        loadConversationHistory()
    }
    
    struct ConversationMessage: Codable {
        let role: String // "user" or "assistant"
        let content: String
        let timestamp: Date
    }
    
    func clearConversation() {
        conversationHistory.removeAll()
        saveConversationHistory()
    }
    
    private func loadConversationHistory() {
        if let data = UserDefaults.standard.data(forKey: "conversationHistory"),
           let decoded = try? JSONDecoder().decode([ConversationMessage].self, from: data) {
            conversationHistory = decoded
        }
    }
    
    private func saveConversationHistory() {
        if let encoded = try? JSONEncoder().encode(conversationHistory) {
            UserDefaults.standard.set(encoded, forKey: "conversationHistory")
        }
    }
    
    func setMaxHistoryCount(_ count: Int) {
        guard count > 0 else { return }
        let oldMaxCount = maxHistoryCount
        maxHistoryCount = count
        
        // Trim existing history if new limit is smaller
        if conversationHistory.count > maxHistoryCount {
            conversationHistory = Array(conversationHistory.suffix(maxHistoryCount))
        }
    }
    
    var currentHistoryCount: Int {
        return conversationHistory.count
    }
    
    func sendMessage(_ message: String) async throws -> String {
        let apiKey = UserDefaults.standard.string(forKey: "replicateAPIKey") ?? ""
        guard !apiKey.isEmpty else {
            throw ReplicateError.missingAPIKey
        }
        
        isLoading = true
        lastError = nil
        
        defer {
            isLoading = false
        }
        
        // Add user message to history
        let userMessage = ConversationMessage(
            role: "user", 
            content: message, 
            timestamp: Date()
        )
        conversationHistory.append(userMessage)
        
        // Trim history if it exceeds max count
        if conversationHistory.count > maxHistoryCount {
            conversationHistory = Array(conversationHistory.suffix(maxHistoryCount))
        }
        
        saveConversationHistory()
        
        do {
            let contextualPrompt = buildContextualPrompt(newMessage: message)
            let predictionID = try await createPrediction(message: contextualPrompt)
            let response = try await pollForCompletion(predictionID: predictionID)
            
            // Add AI response to history
            let aiMessage = ConversationMessage(
                role: "assistant",
                content: response,
                timestamp: Date()
            )
            conversationHistory.append(aiMessage)
            saveConversationHistory()
            
            return response
        } catch {
            // Remove the user message from history if request failed
            if let lastIndex = conversationHistory.lastIndex(where: { $0.role == "user" && $0.content == message }) {
                conversationHistory.remove(at: lastIndex)
            }
            lastError = error.localizedDescription
            throw error
        }
    }
    
    private func buildContextualPrompt(newMessage: String) -> String {
        if conversationHistory.isEmpty {
            return newMessage
        }
        
        var contextPrompt = "Previous conversation:\n"
        
        // Include recent conversation history (excluding the current user message we just added)
        let relevantHistory = Array(conversationHistory.dropLast())
        
        for message in relevantHistory.suffix(10) { // Last 10 messages for context
            let rolePrefix = message.role == "user" ? "User: " : "Assistant: "
            contextPrompt += "\(rolePrefix)\(message.content)\n"
        }
        
        contextPrompt += "\nCurrent message:\nUser: \(newMessage)\n\nPlease respond naturally, taking the conversation context into account:"
        
        return contextPrompt
    }
    
    private func createPrediction(message: String) async throws -> String {
        let apiKey = UserDefaults.standard.string(forKey: "replicateAPIKey") ?? ""
        guard let url = URL(string: "\(baseURL)/predictions") else {
            throw ReplicateError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let body: [String: Any] = [
            "version": "anthropic/claude-4-sonnet",
            "input": [
                "prompt": message,
                "max_tokens": 1024,
                "temperature": 0.7
            ]
        ]
        
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await session.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ReplicateError.invalidResponse
        }
        
        guard httpResponse.statusCode == 201 else {
            throw ReplicateError.httpError(httpResponse.statusCode)
        }
        
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let predictionID = json?["id"] as? String else {
            throw ReplicateError.invalidResponse
        }
        
        return predictionID
    }
    
    private func pollForCompletion(predictionID: String) async throws -> String {
        let apiKey = UserDefaults.standard.string(forKey: "replicateAPIKey") ?? ""
        guard let url = URL(string: "\(baseURL)/predictions/\(predictionID)") else {
            throw ReplicateError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
        
        let maxRetries = 30
        var retries = 0
        
        while retries < maxRetries {
            let (data, response) = try await session.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                throw ReplicateError.invalidResponse
            }
            
            guard httpResponse.statusCode == 200 else {
                throw ReplicateError.httpError(httpResponse.statusCode)
            }
            
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            
            guard let status = json?["status"] as? String else {
                throw ReplicateError.invalidResponse
            }
            
            switch status {
            case "succeeded":
                guard let output = json?["output"] as? [String] else {
                    throw ReplicateError.invalidResponse
                }
                let fullResponse = output.joined()
                return fullResponse
            case "failed":
                let error = json?["error"] as? String ?? "Unknown error"
                throw ReplicateError.predictionFailed(error)
            case "processing", "starting":
                try await Task.sleep(nanoseconds: 1_000_000_000)
                retries += 1
            default:
                throw ReplicateError.unknownStatus(status)
            }
        }
        
        throw ReplicateError.timeout
    }
}

enum ReplicateError: LocalizedError {
    case missingAPIKey
    case invalidURL
    case invalidResponse
    case httpError(Int)
    case predictionFailed(String)
    case unknownStatus(String)
    case timeout
    
    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Replicate API key not set"
        case .invalidURL:
            return "Invalid API URL"
        case .invalidResponse:
            return "Invalid response from API"
        case .httpError(let code):
            return "HTTP error: \(code)"
        case .predictionFailed(let error):
            return "Prediction failed: \(error)"
        case .unknownStatus(let status):
            return "Unknown status: \(status)"
        case .timeout:
            return "Request timeout"
        }
    }
}

