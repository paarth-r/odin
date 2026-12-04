# odinv2

A sophisticated macOS notch utility application that transforms your MacBook's notch into a powerful, interactive control center with AI chat capabilities.

## Overview

odinv2 extends the functionality of your MacBook's notch, providing an elegant and intuitive interface for music control, calendar integration, file management, and AI-powered conversations—all accessible directly from your menu bar.

## Features

### 🎵 Media Control
- **Music Player Integration** - Control Apple Music, Spotify, and YouTube Music
- **Visual Audio Spectrum** - Real-time music visualizer with customizable colors
- **Playback Controls** - Play, pause, skip, shuffle, and repeat functionality
- **Album Art Display** - Beautiful album artwork with lighting effects

### 📅 Calendar Integration
- **Event Display** - View upcoming calendar events directly in the notch
- **Multi-Calendar Support** - Integrate with all your calendar accounts
- **Quick Access** - Hover to see your schedule without leaving your workflow

### 💬 AI Chat
- **Bring Your Own Provider** - Claude, OpenAI, Replicate, OpenRouter, Ollama, or any endpoint that speaks a supported API format
- **Provider Dropdown** - Switch providers from the chat header; keys and model names are remembered per provider
- **Conversation Memory** - Maintains context across your chat sessions
- **Persistent History** - Chat history saved locally and restored on app restart
- **Copy & Paste** - Easy message copying and clipboard integration

### Browser
- **Web in the Notch** - A full WebKit browser as its own tab, with back, forward, reload, an address bar that also searches, and a load progress line
- **Home Page** - New tabs open to google.com
- **Tabs** - Open several pages at once; the tab strip appears once there is more than one, and links that ask for a new window open in a new tab
- **Pop Out** - Move the browser into a resizable floating window that can stay on top of everything, then send it back to the notch; pages, scroll positions and tabs carry over both ways
- **Still an Agent App** - The floating window takes keyboard focus without activating odinv2, so there is no Dock icon or menu bar at any point
- **Autocomplete** - The address bar suggests pages you have visited (kept locally) and live search suggestions as you type; arrow keys pick one, Escape dismisses. Search suggestions send what you type to Google; typed addresses are not sent
- **Saved Logins** - Cookies and site data are stored on disk and shared by every tab, so sign-ins survive closing a tab or relaunching

### 📚 File Management
- **Shelf Feature** - Drag and drop files directly into the notch
- **AirDrop Integration** - Seamless file sharing capabilities
- **Quick Access** - Organize and manage files without opening Finder

### 🔋 System Monitoring
- **Battery Status** - Real-time battery level and charging status
- **Power Notifications** - Alerts for charging and low battery states
- **Energy Efficiency** - Optimized for minimal system impact

### ⚙️ Customization
- **Gesture Controls** - Customizable swipe gestures for opening/closing
- **Appearance Options** - Customize colors, sizes, and visual effects
- **HUD Replacements** - Replace system HUDs with notch-based controls
- **Multi-Display Support** - Works across all connected displays

## System Requirements

- **macOS 14 Sonoma** or later
- **Apple Silicon** or Intel Mac
- **Notch-equipped MacBook** (for full feature set)

## Installation

### Building from Source

#### Prerequisites

- macOS 14 Sonoma or later
- Xcode 16 or later
- Swift 5.9 or later

#### Build Instructions

1. **Clone the Repository**
   ```bash
   git clone https://github.com/paarth-r/odin.git
   cd odin/boring.notch
   ```

2. **Open in Xcode**
   ```bash
   open boringNotch.xcodeproj
   ```

3. **Build and Run**
   - Select your target device in Xcode
   - Press `Cmd + R` or click the Run button
   - The app will build and launch automatically

## Configuration

### AI Chat Setup

To enable the AI chat feature:

1. Launch odinv2 and open the **Chat** tab in the notch
2. Pick a provider from the dropdown (Claude is the default)
3. Paste an API key — the "Get an API key" link goes straight to the right page
4. Start chatting

Odin talks to any endpoint that speaks one of three API formats, so you are not
locked to a single vendor:

| Provider | Format | Key needed |
| --- | --- | --- |
| Claude (Anthropic) | Anthropic Messages | Yes |
| OpenAI | OpenAI Chat Completions | Yes |
| Replicate | Replicate Predictions | Yes |
| OpenRouter | OpenAI Chat Completions | Yes |
| Ollama (local) | OpenAI Chat Completions | No |
| Enter your own URL… | Your choice of the three | Optional |

Choosing **Enter your own URL…** lets you point Odin at a self-hosted or
unlisted service — LM Studio, vLLM, Together, Groq, an internal gateway,
anything. Give it the base URL, pick the format that endpoint implements, and
set the model name.

See [CHAT_FEATURE_README.md](CHAT_FEATURE_README.md) for the full provider
reference, request shapes, and troubleshooting.

## Usage

### Basic Navigation

- **Hover** over the notch to expand and reveal controls
- **Click** the notch to toggle open/closed state
- **Swipe** down to open (if gestures are enabled)
- **Swipe** up to close (if enabled)

### Tab Navigation

- **Home** - Music controls, calendar, and camera preview
- **Shelf** - File management and AirDrop
- **Chat** - AI conversation interface
- **Browser** - Web pages, with tabs and a pop-out floating window

### Keyboard Shortcuts

Customizable keyboard shortcuts available in Settings for quick access to all features.

The browser has its own fixed set:

| Shortcut | Action |
| --- | --- |
| Cmd-L | Focus the address bar |
| Cmd-T / Cmd-W | New tab / close tab |
| Cmd-1 to Cmd-9 | Jump to a tab (Cmd-9 is the last) |
| Cmd-Shift-[ / Cmd-Shift-] | Previous / next tab |
| Cmd-[ / Cmd-] | Back / forward |
| Cmd-R | Reload, or stop while loading |
| Cmd-Plus / Cmd-Minus / Cmd-0 | Zoom in / out / reset |

Closing the last tab while it is still on its home page, in the floating window, returns the browser to the notch.

## Architecture

odinv2 is built with modern Swift and SwiftUI, following clean architecture principles:

- **Modular Design** - Feature-based component organization
- **Observable Pattern** - Reactive state management with Combine
- **Service Layer** - Separated business logic and API interactions
- **Extension System** - Extensible architecture for future features

## Privacy & Security

- **Local Storage** - All data stored locally on your device
- **No Telemetry** - Zero data collection or tracking
- **API Key Security** - API keys stored locally in UserDefaults, never transmitted anywhere except the provider you selected
- **Conversation Privacy** - Chat history is stored on your Mac; messages go only to the provider you configured

## Contributing

We welcome contributions! Please follow these guidelines:

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

## License

This project is based on the original boring.notch by TheBoredTeam. Please refer to the LICENSE file for details.

## Acknowledgments

- Built upon the excellent foundation of [boring.notch](https://github.com/TheBoredTeam/boring.notch)
- AI capabilities powered by whichever provider you configure — [Anthropic](https://www.anthropic.com), [OpenAI](https://openai.com), [Replicate](https://replicate.com), [OpenRouter](https://openrouter.ai), [Ollama](https://ollama.com), or your own endpoint
- Music integration inspired by modern macOS design patterns

## Support

For issues, feature requests, or questions:

- **GitHub Issues**: [https://github.com/paarth-r/odin/issues](https://github.com/paarth-r/odin/issues)
- **Repository**: [https://github.com/paarth-r/odin](https://github.com/paarth-r/odin)

---

**odinv2** - Elevating your MacBook notch experience.
