# Apple Watch UI demo (phase 1)

The complete enum inventory, screenshot map, transition table and intentional terminal/quiescent states are in [watch-statechart.md](watch-statechart.md).

`HermesWatch` is a single-target SwiftUI watchOS 26 app, independently runnable with an iPhone companion. It is embedded in the iOS app, not Catalyst. The shared `HQ_APP_BUNDLE_ID` identity table gives it `<iPhone bundle>.watchkitapp`; the original and App Store overlays inherit the target and dependency without duplicating them. `HermesWatchComplication` is an offline WidgetKit launcher with no count or network.

## Data boundary

`HermesKit/Watch/WatchConversation.swift` is Foundation-only, compiled into both the phone and watch. `WatchConversationSource` is the phase-two injection boundary. The demo implementation keeps main chats, threads, read state, approvals and new chats in memory. Relaunching resets the demo. `WatchStore` consumes the source's asynchronous stream of cumulative reply text, so a phase-two source can yield live gateway updates without changing the renderer or store. The demo source alone owns the simulated delay/word cadence; nothing creates a socket, reads credentials or calls a gateway. Completion uses WatchKit success haptics, not speech.

Existing `Bot` and `ChatMessage` in `HermesKit/Contracts.swift` are Foundation/Sendable types, but the file is not a standalone module: `Bot` depends on `NeedsInput`/`BotPresence`, and `ChatMessage` on `ChatPart`, attachments, plugin cards, reactions and other app-wide contracts. Importing all HermesKit also brings platform-specific transport, audio and stores. The local packages are not an existing watch-ready chat-model module (WallpaperArt declares iOS/macOS, for example). Rather than port that graph for an offline UI milestone, the watch uses small prefixed projections. Phase two should adapt shared account-qualified wire models into these projections, or extract a truly platform-neutral contracts package; do not copy gateway parsing here.

## UI

- The bots list is a crown-scrolled column of large round **avatars** with the bot's name under each and an unread badge on the avatar; there is no message preview. The most recently opened bot is on top; opening a bot clears its badge. The system title slot beside the clock shows the environment name (the account or gateway; "Demo" in the demo), supplied by `WatchConversationSource.environmentName`. There is no "Bots" title and no "Demo · offline" caption.
- Avatars: `WatchBot.avatar` is a `WatchAvatar`, either `.asset(name)` (demo: synthetic images in `WatchApp/Assets.xcassets`, generated with CoreGraphics, no photos, no metadata) or `.remote(URL)` (stage two: the bot's real avatar from the server, loaded with `AsyncImage`). The initial is only the fallback when there is no image. The same avatar marks the bot in the middle of the chat's bottom bar and in each bot message header.
- Main chat with full prose and simplified inline Markdown; code fences (including incomplete streaming fences) and Markdown tables become “Show on iPhone” controls. These explain the manual handoff; no transfer is implied.
- **Liquid Glass (watchOS 26):** bubbles use `.glassEffect` (user bubbles tinted blue), every button uses `.buttonStyle(.glass)` or `.glassProminent` (Run, dictation Send), and the bottom bar is one `GlassEffectContainer`. "Show on iPhone", "Thread · N replies" and the approval buttons are glass. The bar keeps Write (keyboard), the bot avatar (a marker, no action) and the microphone visible while the transcript scrolls underneath; its gradient is only as tall as the bar and the transcript keeps clearance so the last message is fully readable. When more content is below, the avatar slot becomes a down-arrow, so nothing is covered. A **New Chat** button (`square.and.pencil`) is the system `topBarTrailing` toolbar item.
- Bundled synthetic landscape thumbnail, file name, collapsed thread link and same chat renderer for threads.
- Command approvals follow the current iPhone chat's `PromptLayout.buttonTitle` / `ApprovalDockCard`: **Run**, **Reject**, and **More…** → **Allow for This Chat** / **Always Allow…**. Always Allow requires confirmation. All decisions are explicitly local demo decisions; no command executes and no permission is persisted. Push notification labels (“Approve Once” / “Deny”) are not the current in-chat command labels.
- Microphone starts **inline simulated dictation**, never a system sheet: a blue waveform bubble with no caption, X to cancel, and a prominent glass up-arrow with a countdown ring around it. Three seconds of simulated speech are followed by two seconds of silence; the send ring fills, speech resets it, and silence auto-sends. The bubble shows “Transcribing…” for 1.5 seconds, then becomes fixture text and starts a demo reply. `WatchDictationEngine` separates level events and async transcription from UI; `WatchSilenceCountdown` is a deterministic reducer. Cancel/back invalidates pending transcription and sends nothing. No audio is recorded.
- The keyboard button is a `TextFieldLink`: it opens the system text input directly (no intermediate screen). Done sends the message; Cancel sends nothing.
- No message-level quick-reply/suggestion contract was found in the phone's `App/Chat` renderer/composer. Command-completion and keyboard AutoFill suggestions are different features, so no reply pills were invented.
- The toolbar New Chat button creates a separate in-memory demo conversation for the same bot. There is no chat menu and no "Simulate reply". Sign-in preview explains that account transfer is unavailable.
- Streaming text goes through `WatchMessageFormatter.displayMarkdown`, which hides unclosed `**`, `*`, `_`, `~~` and backticks until the pair is complete.

## Verification

Generate with `xcodegen generate -q`. Build/test the `HermesWatch` scheme for a watchOS simulator. Keep DerivedData explicitly scoped. The `HermesWatchTests` target exercises formatting (including unclosed streaming markers), avatars and the environment name, thread isolation, read state, activity ordering, streaming-row replacement and local approval resolution.

DEBUG-only `-WatchDemoScreen chat|details|thread|working|streaming|approval|signin` opens production views on the same fixtures, for repeatable screenshot capture. `details` scrolls to the real table/code message. Normal launch opens the bots list. No debug transport or account reset exists.

## Phone transcription reference (phase two)

The phone's recorder UI is `App/Chat/Voice/MemoController`; `LiveChatSession+Memo.swift` creates an optimistic memo row, stages audio through `HermesKit/Voice/MemoUploader.swift`, rewrites the row with the transcript and enters the normal prompt pipeline. The staging path resolves the files root, uploads via `/api/files/upload-stream`, attaches through `file.attach`, and cleans its staging folder. Without already-settled live words, transcription is an authenticated profile-qualified `POST /api/audio/transcribe` (JSON audio data URL and MIME type); the response's `transcript` becomes text. Transcription is cached per take to avoid duplicate paid calls. When live words are enabled, `GatewayWords` can use `/api/audio/transcribe-stream`; settled words bypass the later paid transcription. These existing phone services depend on the app's account/transport/audio lifecycle and are not linked to the watch demo. Phase two should reuse their wire rules behind `WatchDictationEngine`, with bounded audio, cancellation, no automatic retry after uncertain submission and explicit account/session fencing.

## Phase two risks / not implemented

- No networking, sign-in or WatchConnectivity transfer, credential storage, push, TTS or live voice.
- Add account/profile/canonical main-session identity, sign-out fencing, secure transfer, expiry and watch/iPhone reachability before replacing the demo source. Never use bot display names as production session identity.
- Real streaming needs cancellation, foreground/background budgets, reconnect and explicit delivery uncertainty; demo tasks are finite in-process streams, not a transport design.
- Approval IDs, expiry, authorization capabilities and another client's answer must come from the server; never replay a demo choice on a live request.
- Unread counts and thread reply counts are fixtures, not a promise that the current gateway exposes authoritative counts.
- Media is bundled and offline. Real thumbnails require bounded decoding, caching and authenticated loading; phone-opening controls need account-qualified handoff routes.
- Device signing/provisioning and App Store watch assets must be validated before distribution. A simulator build is not distribution acceptance.