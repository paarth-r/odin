# Chat — AI provider reference

The Chat tab talks to **any endpoint that speaks one of three API formats**.
Providers are chosen from a dropdown; there is no vendor lock-in and no
hardcoded key anywhere in the source.

## Quick start

1. Open the notch and go to the **Chat** tab.
2. Pick a provider from the **Provider** dropdown. Claude is the default.
3. Paste your API key. The **Get an API key** link opens the right page for
   that provider.
4. Send a message.

Settings are also reachable later from the gear icon in the chat header.

## Supported wire formats

Odin implements three request/response shapes. Everything else is just a base
URL and a model name.

| Format | Request | Auth header | Response read from |
| --- | --- | --- | --- |
| **Anthropic Messages** | `POST {base}/messages` | `x-api-key` + `anthropic-version: 2023-06-01` | `content[]` — every `type: "text"` block, concatenated |
| **OpenAI Chat Completions** | `POST {base}/chat/completions` | `Authorization: Bearer …` | `choices[0].message.content` |
| **Replicate Predictions** | `POST {base}/predictions`, then poll `GET {base}/predictions/{id}` | `Authorization: Token …` | `output` (string or joined string array) |

If a service returns one of those shapes, it works — regardless of who runs it.

## Built-in providers

| Provider | Base URL | Format | Default model | Key |
| --- | --- | --- | --- | --- |
| Claude (Anthropic) | `https://api.anthropic.com/v1` | Anthropic | `claude-opus-5` | [console.anthropic.com](https://console.anthropic.com/settings/keys) |
| OpenAI | `https://api.openai.com/v1` | OpenAI | `gpt-4o` | [platform.openai.com](https://platform.openai.com/api-keys) |
| Replicate | `https://api.replicate.com/v1` | Replicate | `anthropic/claude-4-sonnet` | [replicate.com](https://replicate.com/account/api-tokens) |
| OpenRouter | `https://openrouter.ai/api/v1` | OpenAI | `anthropic/claude-opus-4.5` | [openrouter.ai](https://openrouter.ai/keys) |
| Ollama (local) | `http://localhost:11434/v1` | OpenAI | `llama3.2` | none |

The **Model** field is editable for every provider — the values above are only
the defaults.

## Using your own endpoint

Select **Enter your own URL…** from the dropdown and fill in three fields:

- **Base URL** — the API root *without* the path, e.g. `https://your-host/v1`.
  Odin appends `/messages`, `/chat/completions`, or `/predictions` itself. A
  trailing slash is trimmed for you.
- **API format** — which of the three shapes above the endpoint implements.
  OpenAI Chat Completions is the safe guess; it's what most gateways and local
  runtimes emulate.
- **Model** — whatever model string that endpoint expects.

The API key is optional here, since local and internal endpoints are often
unauthenticated. When it's set, it's sent using the auth header for the chosen
format.

Known-good examples:

| Service | Base URL | Format |
| --- | --- | --- |
| LM Studio | `http://localhost:1234/v1` | OpenAI |
| vLLM | `http://your-host:8000/v1` | OpenAI |
| Together AI | `https://api.together.xyz/v1` | OpenAI |
| Groq | `https://api.groq.com/openai/v1` | OpenAI |
| Anthropic-compatible proxy | your proxy root | Anthropic |

## Slash commands

Type `/` in the input to see the command list; click one to fill it in.

| Command | Description | Anthropic only |
| --- | --- | --- |
| `/help` | List commands, marking unavailable ones | no |
| `/clear` | Clear the conversation | no |
| `/model [name]` | Show or set the model; bare family names auto-resolve | no |
| `/provider [id]` | Show or switch provider | no |
| `/effort [low\|medium\|high\|xhigh\|max]` | Show or set `output_config.effort` | **yes** |
| `/thinking [on\|off]` | Toggle adaptive thinking | **yes** |
| `/usage` | Token counts from the last reply | **yes** |

On Anthropic endpoints `/model` accepts a bare family name and resolves it to
the current model, the way Claude Code does:

| You type | You get |
| --- | --- |
| `/model opus` | `claude-opus-5` |
| `/model sonnet` | `claude-sonnet-5` |
| `/model haiku` | `claude-haiku-4-5` |
| `/model fable` | `claude-fable-5` |
| `/model mythos` | `claude-mythos-5` |

To pin a specific version, type the full ID — `/model claude-sonnet-4-6` is
passed through untouched. Anything containing a hyphen, slash or space is
treated as explicit, so namespaced IDs like `anthropic/claude-opus-4.5` survive.
Aliases only apply to the Anthropic format; on OpenAI, Replicate or OpenRouter
the argument is used verbatim.

`/effort`, `/thinking` and `/usage` map onto Anthropic Messages API concepts, so
they refuse to run against an endpoint speaking another format rather than
sending a parameter it would reject. They still appear in the suggestion list,
marked "Anthropic only", so they stay discoverable. The other commands are pure
client-side state and work against any provider.

Two API constraints are enforced client-side so the server doesn't 400:

- Thinking uses `{"type": "adaptive"}`. The older fixed `budget_tokens` budget
  is rejected on current models.
- Disabling thinking is only legal at effort `high` or below. `/effort xhigh`
  with thinking off re-enables thinking and says so; `/thinking off` at
  `xhigh`/`max` refuses and points at `/effort high`.

Command output renders as a full-width note with a terminal glyph rather than a
chat bubble, and notes are never replayed to the model as context.

## Markdown rendering

Assistant replies are parsed and rendered rather than shown as raw text:

- **bold**, *italic*, ~~strikethrough~~, `inline code`, and links
- fenced code blocks, with the language tag and a copy button; long lines scroll
  sideways instead of wrapping
- tables, with a header row and zebra striping
- bulleted and numbered lists, block quotes, headings, and `---` rules

Inline styling comes from Foundation's markdown parser; block structure it
doesn't handle (fences, tables, lists, quotes, rules) is parsed in
`ChatMarkdownView.swift`. Table cells honor escaped pipes (`\|`), so a cell can
contain a literal `|`.

Your own messages and error text are shown verbatim — running them through the
renderer would mangle what you typed.

The system prompt tells the model what's renderable and asks it to keep tables
to three columns or fewer, since wide tables read badly in a narrow panel.

## Input

- **Return** sends, **Shift+Return** inserts a newline.
- The field grows to 4 lines, then scrolls.
- Multi-line paste is preserved as-is (⌘V or the clipboard button).

This is an `NSTextView` (`ChatInputField`) rather than a SwiftUI `TextField`,
because AppKit's field editor treats Shift+Return as "extend selection" — with a
plain `TextField` the chord highlights text instead of inserting a line break,
and no arrangement of `.onKeyPress` avoids it. Owning the text view lets
`keyDown` intercept Return before the field editor sees it.

## Behavior

- **Context** — the last 10 turns are sent with each request. For Anthropic and
  OpenAI these go in the native `messages` array; Replicate takes a single
  prompt string, so history is flattened into it.
- **History** — the last 20 messages persist in `UserDefaults` and survive
  restarts. The trash icon clears them.
- **Responses** are non-streaming, capped at 4096 output tokens. On Anthropic
  that ceiling covers thinking *and* the reply, which is why it isn't lower.
- **Errors** are shown inline as a red bubble rather than a silent failure, and
  the message that triggered them stays in the transcript.

## Where settings live

All in `UserDefaults`, keyed per provider so switching back and forth doesn't
lose anything:

| Key | Holds |
| --- | --- |
| `ai.providerID` | Selected provider |
| `ai.key.<providerID>` | That provider's API key |
| `ai.model.<providerID>` | That provider's model override |
| `ai.custom.baseURL` | Custom endpoint base URL |
| `ai.custom.format` | Custom endpoint wire format |
| `ai.chatMessages` | Persisted transcript |
| `ai.anthropic.effort` | Effort level (Anthropic) |
| `ai.anthropic.thinking` | Adaptive thinking on/off (Anthropic) |

Keys from the older Replicate-only build (`replicateAPIKey`) are migrated to
`ai.key.replicate` automatically on first launch.

## Troubleshooting

| Symptom | Cause |
| --- | --- |
| "Finish setting up your AI provider first." | Base URL, model, or a required key is blank. |
| `HTTP 401` / `403` | Key is wrong, expired, or lacks access to that model. |
| `HTTP 404` | Base URL is wrong — check you gave the root (`…/v1`) and not a full endpoint path. |
| "response in an unexpected format" | The endpoint doesn't implement the format you selected. Try a different one in the dropdown. |
| "The model declined to answer that request." | Anthropic returned `stop_reason: "refusal"`. |
| Request times out on Replicate | Predictions are polled for 60s; long-running models may exceed it. |
| Ollama refuses to connect | Make sure `ollama serve` is running and the port matches the base URL. |

## Source layout

| File | Contains |
| --- | --- |
| `boringNotch/managers/AIChatService.swift` | Providers, wire formats, settings store, and the three request implementations |
| `boringNotch/components/Notch/NotchChatView.swift` | Chat UI, message bubbles, provider form, and the `NSTextView` input |
| `boringNotch/components/Notch/ChatMarkdownView.swift` | Markdown block parser and renderer (tables, code, lists) |
| `boringNotch/managers/ChatCommands.swift` | Slash command definitions and token-usage formatting |

`AIChatService.shared` owns the transcript — the view renders it directly, so
there is no second copy to keep in sync.

## Privacy

- Keys and history are stored locally in `UserDefaults`, never uploaded.
- Messages go only to the provider you configured. Odin adds no telemetry and
  contacts no third party of its own.
- If you use a local endpoint (Ollama, LM Studio, vLLM), nothing leaves your
  machine at all.
