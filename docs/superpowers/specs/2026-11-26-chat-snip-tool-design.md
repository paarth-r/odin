# odinv2 Chat Snip Tool — Design

Date: 2026-11-26
Status: Draft, awaiting approval

## Intent and why

Asking the chat about something on screen currently means leaving odin:
Cmd+Shift+4, drag, then come back and paste. This adds a snip button to the
chat composer that collapses those steps into one — click the button, drag a
region anywhere on screen, and the crop lands in the composer's attachment tray
ready to send with a typed question.

The motivation is purely workflow convenience: fewer steps to ask the chat
about what you're looking at. This is **not** built to hide activity from any
monitoring software, and explicitly does not include anything aimed at that
(see Non-goals).

## Goals

- A snip button in the chat composer (visible only when the active provider
  accepts images, matching the existing `supportsImages` gate).
- Clicking it lets the user drag a rectangle over any part of any display.
- On mouse-up, the selected region is captured, downscaled through the existing
  `ChatImage` path, and added to `pendingAttachments` as a thumbnail — exactly
  where pasted images land today.
- The notch reopens to the Chat tab (if closed/on another tab) so the user sees
  the thumbnail and can type a question, then send normally.
- First use triggers the system's one-time Screen Recording permission prompt;
  a denied/not-yet-granted state is handled gracefully with a clear message, not
  a silent failure.

## Non-goals

- Sending the crop immediately with no text. Chosen behavior is: crop waits in
  the tray, user types a question, then sends (reuses the paste path).
- Image support for non-Anthropic providers. Snip is gated to `supportsImages`,
  same as paste. Adding OpenAI/other vision is a separate effort.
- Editing/annotating the crop (arrows, redaction, markup).
- A global hotkey to snip without opening the notch first. Possible later; out
  of scope here.

## Anti-goals (what would make this a failure even if it "works")

- **The notch stealing keyboard focus from the frontmost app.** The snip flow
  must never pull the keyboard away from the app the user is in. Capturing a
  region, and the thumbnail appearing, must leave the user's app's focus
  untouched. The keyboard only moves to the notch when the user deliberately
  clicks into the chat input to type — never on snip, drag, or tab-open.
- Any behavior whose purpose is to evade monitoring/observation software
  (excluding the window from screen capture, hiding it from window lists,
  suppressing logs, timing to dodge a watcher). Out of bounds by request.

## Constraints

- **Sandboxed app** (`com.apple.security.app-sandbox`). Capture must work within
  the sandbox. ScreenCaptureKit works sandboxed with the Screen Recording
  TCC grant; no new static entitlement is required (the grant is a runtime TCC
  prompt, not an entitlement).
- **Deployment target macOS 14.0.** The rect-cropping convenience
  `SCScreenshotManager.captureImage(in:)` is **15.2+** and must NOT be used.
  On 14 the region crop is done with `SCScreenshotManager.captureImage(
  contentFilter:configuration:)` using `SCContentFilter(display:excludingWindows:)`
  plus `SCStreamConfiguration.sourceRect` and explicit `width`/`height` set to
  the rect size times the display's backing scale (Retina). The capture must
  exclude odin's own overlay windows (and the notch panel) via the filter's
  `excludingWindows`, so the dim layer never appears in the image — this
  exclusion is functional, not monitoring evasion.
- **The notch is a non-activating `NSPanel`** (`BoringNotchWindow`, styleMask
  `[.borderless, .nonactivatingPanel, .utilityWindow, .hudWindow]`,
  `canBecomeKey` gated behind `allowKeyWindow`). The app never calls
  `NSApp.activate` for the notch; it stays an accessory. The selection overlay
  must follow the same discipline so it cannot activate the app or take focus.
- **One panel per display** ("show on all displays"). The overlay must cover the
  display(s) the user drags across and map the selection rect to the right
  display's coordinate space.
- B&W is a Hyperform rule, not odin — odin's chat UI uses its existing styling.

## Approaches considered

**A — Shell out to `/usr/sbin/screencapture -i`.** Least code, uses Apple's own
crosshair, needs no Screen Recording prompt. Rejected: the app is sandboxed and
only spawns its own bundled `mediaremote-adapter`; spawning an arbitrary system
binary is very likely blocked by the sandbox and would fail silently. Would
probably force a rewrite to B anyway.

**B — ScreenCaptureKit + a custom non-activating selection overlay (CHOSEN).**
Draw the crosshair as a full-screen non-activating panel of the same window
class as the notch, capture the dragged rect via `SCScreenshotManager`. More
code and a one-time Screen Recording prompt, but the focus guarantee falls out
of the window class for free, it's the supported 14+ API, and the selection look
is fully controllable.

**C — `CGWindowListCreateImage` / `CGDisplayCreateImage` + custom overlay.**
Rejected: deprecated on 14 and still requires the Screen Recording grant, so no
advantage over B.

Chosen: **B**.

## How it's built (the decided parts)

New capture subsystem, kept separate from existing chat code:

1. **`SnipController`** (new, `boringNotch/managers/`) — owns the snip session.
   - `beginSnip()`: ensures Screen Recording authorization (via
     ScreenCaptureKit's `SCShareableContent` probe, which triggers the TCC
     prompt on first call); if unauthorized, surfaces a message and aborts.
   - Presents a `SnipOverlayWindow` per screen.
   - On selection complete, maps the rect to display coordinates, captures via
     `SCScreenshotManager.captureImage(...)` scoped to that display and rect,
     produces an `NSImage`, and hands it to a completion callback.
   - **Cancel is mouse-only** (decided with Paarth): a right-click, or a click
     with no drag, dismisses the overlay and captures nothing. No Escape / no
     keyboard handling — the overlay never becomes key, so it never takes the
     keyboard from the frontmost app, and no Input Monitoring / Accessibility
     permission is added. Tears down all overlays cleanly on cancel.

2. **`SnipOverlayWindow` / overlay view** (new) — a full-screen
   `NSPanel` with the SAME non-activating discipline as `BoringNotchWindow`
   (`.nonactivatingPanel`, `canBecomeKey → false`, never `NSApp.activate` —
   so it never takes the keyboard from the frontmost app). Draws the dim +
   crosshair + live selection rectangle, tracks the drag via
   `mouseDown/Dragged/Up` (mouse events reach a non-key panel; keyDown would
   not). Right-mouse-down, or a left click with no drag, cancels. Covers all
   screens (one overlay per `NSScreen`, matching the notch's multi-display
   handling).

3. **Wiring into chat:**
   - Add a snip button to `composer` in `NotchChatView.swift`, beside the paste
     button, gated on `service.supportsImages`.
   - Tapping it calls `SnipController.beginSnip`. Completion converts the
     `NSImage` via the existing `ChatImage.attachment(from:)` and calls
     `service.attach(...)` — the identical path `handlePastedImage` uses.
   - After attach, set `BoringViewCoordinator.shared.currentView = .chat` and
     open the notch so the thumbnail is visible. (Builder resolves which
     per-screen `BoringViewModel` to open — the one on the screen the notch is
     already shown on; the coordinator is shared.)
   - Crucially: the snip button's tap, the overlay, and the attach must NOT call
     `enableWindowFocus()` / `focusInput()`. The keyboard stays with the user's
     app until they click the input themselves.

4. **Focus-rule change (the "don't yank focus" fix).** The current code grabs
   the keyboard too eagerly, in more places than one, so this is more than
   deleting one line. The builder must:
   - Remove the automatic `focusInput()` from `NotchChatView.onAppear`
     (line ~134) **and** from `.onChange(of: showSettings)` (line ~136) — both
     grab the keyboard without a deliberate click.
   - Remove the root-level `.simultaneousGesture(TapGesture().onEnded {
     enableWindowFocus() })` (line ~132), which fires on ANY tap in the chat
     view, including the snip button. Focus must be taken only by deliberate
     interaction with a text-entry control: keep/scope `focusInput()` to the
     input field's own tap (`.onTapGesture` on the composer field, line ~389)
     and the paste button. The snip button must NOT be inside a gesture that
     grabs focus — place it so its tap reaches `SnipController` without routing
     through `focusInput()`/`enableWindowFocus()`.
   - Return key status to the user's app when the notch closes. `close()`
     (`BoringViewModel.swift:193`) has no reference to the panel, and
     `disableWindowFocus()` is private to the view, so add an
     `onChange(of: vm.notchState)` in `NotchChatView` that, on `.closed`, calls
     `disableWindowFocus()`. Note `disableKeyWindow()` only flips `canBecomeKey`
     and does not resign key status, so the builder must also explicitly resign
     (e.g. order the panel out of key / `resignKey`) so keystrokes actually go
     back to the frontmost app, not into limbo.
   - Net: opening Chat, snipping, and a thumbnail appearing never move the
     keyboard; only clicking the input to type does, and closing the notch gives
     it back.

5. **Permission UX:** if Screen Recording is not granted, show an inline message
   in the chat (same inline style as settings — no popover/NSOpenPanel, which
   would collapse the notch) pointing the user to System Settings > Privacy &
   Security > Screen Recording. No silent failure.

## Calls settled during the builder check (my decisions, not the builder's)

- **Which `BoringViewModel` to reopen:** the chat view already has
  `@EnvironmentObject var vm` (`NotchChatView.swift:82`); the snip button uses
  its own `vm`. No screen-keyed lookup needed.
- **Notch stays open ("sticky") after a snip.** The notch auto-closes on
  hover-out (`ContentView.swift:118/163` → `vm.close()`), and after a snip the
  mouse is outside the notch, so a plain `open()` would immediately re-close.
  On snip completion the flow sets `currentView = .chat`, opens the notch, and
  suppresses the hover-out close until the user next interacts with or dismisses
  the notch — otherwise the thumbnail flashes and vanishes. Builder picks the
  suppression mechanism (e.g. a one-shot "pinned open" flag consulted by the
  hover-out handler).
- **Notch is NOT required to be visible during the drag.** The capture subsystem
  works off `AIChatService.shared` (a singleton), so the attach succeeds whether
  or not the notch is showing; the sticky-open above brings it back to show the
  result.
- **Multi-display drag:** a selection is clamped to the display where mouse-down
  happened. A rect spanning two displays is cropped to that display, not
  stitched or rejected. Simplest correct behavior; revisit only if it annoys.
- **Provider-change guard:** `service.attach` returns false when
  `!supportsImages`. If the provider changed mid-snip, the snip flow surfaces a
  brief "this provider doesn't accept images" message rather than dropping the
  capture silently.
- **Snip button placement:** beside the paste button in `composer`
  (`NotchChatView.swift:361-372`), gated on `service.supportsImages`, outside any
  focus-grabbing gesture (see focus-rule change).

## What's left to the builder

- Exact overlay rendering (dim level, crosshair style, selection stroke) — match
  odin's existing chat styling; builder's aesthetic call within that.
- Whether drag tracking uses per-overlay `mouseDragged` or a global
  `NSEvent.addLocalMonitorForEvents` — builder picks whichever keeps the
  multi-display rect mapping simplest.
- Resolving the correct `BoringViewModel` to reopen on snip completion.
- Downscale cap reuse: `ChatImage` already caps the long edge and JPEG-encodes;
  builder confirms a full-display snip flows through that unchanged.
- Tests: cover the rect→display coordinate mapping and the authorization-denied
  path. UI/overlay drawing is not unit-tested.

## Ship requirements (per working agreements)

- README update (`CHAT_FEATURE_README.md` and/or `ODINV2_CHANGES.md`) in the
  same PR, not a follow-up.
- Commit at each meaningful step (overlay panel; capture; wiring; focus-rule
  change; docs), split logically.
- This is `paarth-r/odin`, Paarth's own repo (not a shared/team repo), so the
  session's attribution reminder applies: Co-Authored-By trailer on commits and
  the Generated-with line on the PR.
