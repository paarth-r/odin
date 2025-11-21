# Chat Feature - AI Integration with Claude 4 Sonnet

## Overview

The boring notch app now includes a **Chat** tab that integrates with Claude 4 Sonnet through the Replicate API, allowing you to have AI conversations directly from your notch interface.

## Features

- 💬 Real-time chat with Claude 4 Sonnet via Replicate API
- 🧠 **Conversation memory** - Claude remembers your chat history
- 🔑 Secure API key storage in UserDefaults
- 💨 Clean, intuitive chat interface with odin design
- 📋 **Copy to clipboard** - Tap any message to copy
- 📥 **Paste from clipboard** - Quick paste button in input
- 🗑️ Clear chat history
- ⚙️ Easy API key management
- 📱 Responsive message bubbles
- ⏳ Animated loading indicator

## Setup

### 1. Get a Replicate API Key

1. Visit [https://replicate.com/account/api-tokens](https://replicate.com/account/api-tokens)
2. Sign in or create an account
3. Generate a new API token
4. Copy the token

### 2. Configure the App

1. Open the boring notch app
2. Click on the notch to expand it
3. Navigate to the **Chat** tab
4. Enter your Replicate API key in the setup screen
5. Click "Save Key"

### 3. Start Chatting

Once configured, you can:
- Type messages in the input field
- Press Enter or click the send button to send
- **Paste from clipboard** using the clipboard button
- View AI responses in real-time
- **Tap any message to copy it** to clipboard
- Clear chat history with the trash button
- Update your API key anytime using the key button
- Claude will remember your entire conversation for context

## Files Added

### 1. `managers/ReplicateService.swift`
- Manages chat state and API communication
- Handles Replicate API requests with polling
- **Conversation history management** (remembers last 20 messages)
- **Context-aware prompts** - builds contextual prompts from history
- Async/await based modern Swift API
- Comprehensive error handling

### 2. `components/Notch/NotchChatView.swift`
- Main chat interface with odin design
- Message display with bubble UI
- **Copy-to-clipboard** on message tap
- **Paste from clipboard** button
- API key configuration UI
- Input handling and message sending
- Animated loading indicator with bouncing dots
- Window focus management for proper keyboard interaction

### 3. Modified Files
- `enums/generic.swift` - Added `.chat` case to `NotchViews` enum
- `components/Tabs/TabSelectionView.swift` - Added chat tab configuration
- `ContentView.swift` - Added chat view to the switch statement

## API Details

The integration uses:
- **API Endpoint**: `https://api.replicate.com/v1/models/anthropic/claude-3.5-sonnet/predictions`
- **Model**: Claude 3.5 Sonnet by Anthropic
- **Max Tokens**: 1024 (configurable in ChatManager.swift)
- **Temperature**: 0.7 (configurable in ChatManager.swift)

## Customization

You can customize the chat behavior by editing `ReplicateService.swift`:

### Adjust Response Parameters
```swift
let body: [String: Any] = [
    "version": "anthropic/claude-4-sonnet",
    "input": [
        "prompt": message,
        "max_tokens": 1024,     // Adjust response length
        "temperature": 0.7      // Adjust creativity (0.0 - 1.0)
    ]
]
```

### Adjust Conversation Memory
```swift
private var maxHistoryCount = 20  // Change how many messages to remember

// In buildContextualPrompt:
for message in relevantHistory.suffix(10) { // Adjust context window
    // ...
}
```

## Troubleshooting

### "Please set your Replicate API key first"
- You haven't configured your API key yet
- Click the key icon to enter your API key

### "API Error: ..."
- Check your internet connection
- Verify your API key is valid
- Ensure you have credits in your Replicate account

### Messages not appearing
- Wait for the API response (indicated by "Thinking..." message)
- Check the error message display for any issues
- Verify the Replicate service status

## Privacy & Security

- API keys are stored locally in UserDefaults
- **Conversation history persisted locally** - survives app restarts
- **Context awareness** - last 10 messages sent with each request for continuity
- All communication is directly with Replicate's API
- No data is sent to third parties other than Replicate
- Tap any message to copy its content
- All chat data stored locally on your Mac

## Features Already Implemented ✅

- ✅ **Persistent chat history** - survives app restarts
- ✅ Conversation memory (last 20 messages)
- ✅ Context-aware responses
- ✅ Copy to clipboard
- ✅ Paste from clipboard
- ✅ Animated loading states
- ✅ Clean odin-style UI

## Future Enhancements

Potential improvements:
- [ ] Multiple conversation threads
- [ ] Voice input
- [ ] Code syntax highlighting
- [ ] Image attachments
- [ ] Custom model selection
- [ ] Export conversations
- [ ] Markdown rendering

## Credits

- Built for boring notch by the development team
- Powered by Anthropic's Claude 3.5 Sonnet via Replicate
- Uses SwiftUI for the interface

