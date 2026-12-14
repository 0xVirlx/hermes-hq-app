# Watch demo statechart inventory

This is the **phase-one offline demo**, not an authentication/transport state machine. States are orthogonal: an application state, navigation stack, per-conversation chat state, per-view dictation state, presentation state and scroll state can coexist. Only enums hold these states. Boolean properties in the view are adapters into the single presentation enum, not independent stored flags.

Code key:

- **States**: `HermesKit/Watch/WatchState.swift` — `WatchAppState` (with `notice`, `launch(gateways:)`, `noAnswer(from:)`), `WatchGatewayRoute`, `WatchNotice`, `WatchNoticeAction`, `WatchRetryPhase`, `WatchChatState`, `WatchChatPresentation` (with `isApprovalSheet`, `dismissing(_:)`), `WatchScrollState`, `WatchApprovalChoice`.
- **UI**: `WatchApp/HermesWatchApp.swift` — `WatchRootView`, `WatchNoticeView`, `WatchRoute`, `WatchChatView`, `WatchBotTile`, `WatchAvatarView`. All buttons, bubbles, pills and the bottom bar use Liquid Glass (`.buttonStyle(.glass)` / `.glassProminent`, `.glassEffect`, `GlassEffectContainer`).
- **Chat**: `WatchApp/WatchStore.swift` — `WatchStore` (with `appState`, `launch(arguments:)`, `gatewayDidNotAnswer(host:)`, `tryAgain()`, `retryPhase`).
- **Tailnet rule**: `HermesKit/Watch/WatchTailnet.swift` — `WatchTailnet.isTailnetHost(_:)` (`*.ts.net` or IPv4 in 100.64.0.0/10; IPv6 and other hosts are not).
- **DEBUG seam**: `WatchApp/WatchDemoScreen.swift` — `WatchDemoScreen` (`-WatchDemoScreen <screen>`, compiled out of Release).
- **Dictation**: `WatchApp/WatchDictationController.swift` — `WatchDictation`, `WatchDictation.Phase`.
- **Audio abstraction**: `HermesKit/Watch/WatchDictation.swift` — `WatchDictationEngine`, `DemoWatchDictationEngine`, `WatchSilenceCountdown`, `WatchSilenceDetector`, `WatchDictationFailure`; `WatchApp/WatchRecorder.swift` — `RecordingWatchDictationEngine` (AVAudioRecorder), DEBUG `FailingDemoDictationEngine`; `HermesKit/Watch/WatchSpeechWire.swift` — Speech to Text over HTTP.
- **Fixtures**: `HermesKit/Watch/WatchConversation.swift` — `DemoWatchConversationSource` (environment name "Demo", bots with bundled `WatchAvatar.asset` images), `NoGatewayWatchConversationSource` (no bots, nothing to send to, `reconnect()` never answers), `DemoWatchConversationSource.reconnect()` (answers after `reconnectDelay`, 1 s), `WatchMessageFormatter.displayMarkdown` (hides unclosed markers while streaming).
- **Launcher**: `WatchComplication/HermesWatchComplication.swift` — `HermesWatchComplication`, `OpenHQProvider`.

Screenshot names refer to the local acceptance evidence, not resources committed to this public repository. All content is invented. A screenshot proves the visible state, not the physical microphone, haptics, a network request or real sign-in.

## State inventory and screenshots

| Region | Enum state | Screenshot | Exit / terminal status |
| --- | --- | --- | --- |
| Application | `WatchAppState.bots` | `bots.png` (environment name "Demo" top-left, no gear; the system clock top-right; `header-nogear-49.png`) | Navigation or relaunch; not terminal |
| Application | `.noGateway` | `empty.png` (49 mm), `empty-40.png` (40 mm) | Full screen, not a sheet: `iphone` symbol, "Add a gateway on iPhone", one sentence; no buttons, no title, fits without scrolling. A plain launch starts here unless the watch's Keychain holds a handoff; leaves by itself when the iPhone hands a gateway over (`WatchStore.take(_:)`, docs/watch-live.md) |
| Application | `.sshOnly` | `empty-ssh.png`, `empty-ssh-40.png` | Same screen, sentence "This gateway connects through SSH on your iPhone, so it can't be used on Apple Watch."; the iPhone's current gateway uses SSH. Leaves when a handoff with a usable current gateway arrives |
| Application | `.signInExpired` | — (unit-tested: `WatchStoreHandoffTests`) | Same notice layout, `iphone`, "Sign-in expired", "Open Hermes HQ on your iPhone to refresh."; no button. Entered when the current gateway has no cookie and no token, Hermes refused the session (401/403 with Hermes's JSON), or the Nous access token expired. Leaves when the iPhone sends a renewed handoff |
| Application | `.unreachableTailscale` | `unreachable-tailscale.png` (49 mm), `unreachable-tailscale-40.png` (40 mm) | Full screen in place of the bots list: `iphone.radiowaves.left.and.right`, "Can't reach this gateway", "It's only reachable through your iPhone (Tailscale). Keep your iPhone nearby.", one glass Try Again in the bottom toolbar. On 40 mm the four-line sentence leaves no room for the symbol, so `WatchNoticeView` drops it (`ViewThatFits`) rather than hide text behind the button. Try Again → `bots` when the gateway answers (`unreachable-retried.png`); otherwise stays |
| Application | `.rosterMissing` | — (unit-tested: `WatchGatewayTests`) | Notice layout, `iphone`, "No bots yet", "Open this gateway once on your iPhone."; entered when the chosen gateway's `rosterKnown` is false; leaves when another gateway is picked or the iPhone sends a roster |
| Gateway list | `WatchGatewayChoice` (`phone`, `picked`), `WatchAllGatewaysChoice` (`phone`, `watch`, `winner`) | `picker-49.png`, `switched-49.png` (`-WatchDemoScreen gateways` / `gatewaySwitched`), `all-gateways-49.png` (`allGateways`) | Tap the name on the clock's row (arrow only with 2+ gateways) → list, "All Gateways" first when two can be used; pick → that gateway's bots and the combined mode ends; All Gateways → every gateway's bots in one carousel (`WatchStore.pickGatewayRow`); a bot of another gateway opens on its gateway (`WatchStore.focus`); the iPhone's current gateway changing clears the pick |
| Application | `.unreachable` | `unreachable.png`, `unreachable-40.png` | Same screen, `wifi.exclamationmark`, "Check your connection and try again." + Try Again; the symbol fits on 40 mm too; same exits |
| Try Again | `WatchRetryPhase.idle` / `.trying` | `unreachable-trying.png` (spinner in the dimmed button) | `trying` → `idle` when `reconnect()` returns, answered or not |
| Carousel | `WatchCarousel.Phase.settled` | `bots-settled-49.png`, `bots-settled-40.png` | The bots list is a vertical snapping scroll view (`scrollTargetBehavior(.viewAligned)`): exactly one bot rests in the centre, grown on purpose (`WatchCarousel.settledPortrait`, between the clock's row and the bar's button row), its name beneath it, the unread badge on its rim; the neighbours fade out (none stays on screen). The keyboard (left) and microphone (right) buttons stand at the chat bar's own places. Tap on the portrait or a button → `opening`; scrolling → `scrolling`. Reduce Motion: no scaling in motion, a short ease at rest |
| Carousel | `.scrolling` | `bots-scrolling-49.png` | Entered at the first scroll phase change (finger or Digital Crown). Every portrait is small (0.86; neighbours smaller and dimmer by `WatchCarousel.falloff`), each with its name under it, the buttons slide out of the screen to their sides (Reduce Motion: fade). One `.click` haptic for each bot that becomes the nearest to the centre (`center(on:)`). The scroll's own snap (`WatchCarouselSnap`, `.viewAligned` wrapped) reports the row it will end on at the finger's lift (`WatchCarousel.snapTarget`, only a real lift with velocity counts; `released` after the `.decelerating` phase starts). When that target row is within 0.4 of a row (`WatchCarousel.growthStart`) of the middle, the carousel goes to `settled` on it at once (`approach`): the portrait grows with the arrival and the buttons slide in with it (`isArriving`: a row passing the middle on the way only clicks, it does not take the growth away). A finger or the crown touching again (`.tracking`/`.interacting`) shrinks everything at once (`scrollingBegan` drops the target). The scroll view's stop (`.idle`) confirms it (`finishScroll`: the target, else the bot nearest the middle); a brief idle between the lift and the deceleration, with the row still off the middle, waits 120 ms for the next phase. No more 90 ms wait after the stop. Growing and shrinking is a 0.3 s spring without overshoot (`restSpring`) A tap cannot open a chat in this phase, except on the centred row within 0.4 of a row of the middle (v9, `WatchCarousel.rowTap`: after a Digital Crown stop the first tap used to be taken for "scroll there"); a touch that lands on the still decelerating list only stops it and sends no tap gesture, so each row also watches its own touch (`WatchRowTouch`: a short touch that began in the motion, or within 0.35 s of its stop, is the tap; twin taps within 0.4 s count once). Measured on the 49 mm simulator, 10 taps at the Settings row right after a crown stop: 4 of 10 opened before, 10 of 10 after (also 10 of 10 at 0.2 s; a bot's portrait 10 of 10) |
| Carousel | `.opening` | `carousel-49.mp4`, `carousel-49-slow.mp4` (4× slower), `carousel-40.mp4` | `open()` is only taken from `settled` and returns the centred bot (the keyboard opens the system's text input first, the chat then opens with the words; the microphone opens the chat and starts dictation as the Dictation setting says: `WatchChatLaunch`). Plays `WatchChatEntry` below, the portrait flies from its big resting place to the bar's centre; the buttons are already at the bar's places and do not move (places derived from the bar's face, last measured one kept for the carousel). The carousel regains Digital Crown focus when it is the top screen again (`WatchCarousel.ownsCrown`). Late scroll events do not leave `opening`. Back → `settled` on the same bot (the list keeps the order it first showed, so the bot is where it was) |
| Navigation | `WatchRoute.bots` | `bots.png`, `bots-scrolled.png` | Tap a bot (opening plays `WatchChatEntry`, below); settings and threads are pushed on `path`, the open chat is not a pushed route: `WatchRootView.openRoute` |
| Navigation | `.chat(bot:conversation:title:)` | `chat-reading.png`, `chat-bottom.png`, `chat-table.png`, `chat-code.png`, `media-thread-link.png`, `chat-no-new-chat.png` | Back, thread, launcher URL. Always the bot's main chat (its Bot Chat on a live gateway); there is no New Chat |
| Entry | `WatchChatEntry.list` | `bots.png` | Tap a bot's portrait → `mounting` (`WatchRootView.openChat`); a launcher URL or a DEBUG screen goes straight to `open` / `list` without motion |
| Entry | `.mounting` | — (the chat is laid out outside the screen, the portrait stands on its tile) | The bar reports where its face is (`WatchChatStage.landing`), then → `entering` (`place()`, within 15 ms × 20 at most) |
| Entry | `.entering` | `open-anim-49.mp4`, `open-anim-40.mp4` | One 0.42 s spring (`WatchRootView.motion`): the tapped portrait (a flying copy, `flyingPortrait`, the tile's and the bar's own copies stay invisible) shrinks from its tile to the bar's centre, the transcript comes in from above the screen, Back from the left, keyboard from the left and microphone from the right (`WatchChatStage.placed`), the list fades. Logical completion → `open`; Back before that turns around → `leaving` |
| Entry | `.open` | `chat-49.png`, `chat-40.png` | Back (button `watch.back` or a swipe from the left edge) → `leaving` |
| Entry | `.leaving` | `open-anim-49.mp4` (second half) | The same spring in reverse, the portrait back to its tile (its new place if the list was reordered); completion → `list` and the chat is released. Reduce Motion: no flight, a 0.25 s fade both ways |

| Navigation | `.thread(bot:conversation:title:)` | `thread.png`, `thread-reply.png` | Back, launcher URL |
| Chat | `WatchChatState.idle` | `chat-reading.png`, `dict-sent.png` | Send → working; no background timeout |
| Chat | `.working` | `working.png` | First delta → streaming; task error/cancellation → idle |
| Chat | `.streaming` | `streaming.png` | End → idle; error/cancellation → idle |
| Chat | `.awaitingApproval` | `approval-card.png`, `approval-dismissed.png` | The chat shows only the compact approval card. A decision made in the sheet → idle (`approval-resolved.png`); closing the sheet leaves this state; no demo expiry |
| Chat | `.awaitingAnswer` | `question-card-49.png` | The bot's question (`WatchMessage.question`, `asksQuestion`) waits for an answer; Send and the microphone are off, as with an approval. An answer from the card's sheet or inline → `idle`; closing the sheet leaves it waiting. Demo only (`-WatchDemoScreen question`); a live gateway sends questions over the WebSocket only |
| Dictation | `WatchDictation.Phase.idle` | `chat-reading.png` | Mic starts capture; initialization-only baseline |
| Dictation | `.listening` | `dict-listening.png` | Silence, manual Send, Cancel or Back |
| Dictation | `.countingDown` | `dict-countdown.png` | More speech resets; 4 s of silence (1.5 s grace + 2.5 s ring) auto-sends; Send / Cancel / Back |
| Dictation | `.transcribing` | `dict-transcribing.png` | Success → sent; Cancel / Back / error → cancelled |
| Dictation | `.cancelled` | `dict-cancelled.png` | **Quiescent end of this take**, not absorbing: Mic starts another take; no message is added |
| Dictation | `.sent` | `dict-sent.png` | **Quiescent end of this take**, not absorbing: after chat settles Mic starts another take |
| Dictation failure | `WatchDictation.failure != nil` (with `.cancelled`) | `dict-stt-off-49.png`, `dict-stt-off-40.png`, `dict-mic-off-49.png`, `dict-no-speech-49.png` | A system alert with the iPhone's words; OK clears it (`dismissFailure()`); Mic starts another take |
| Dictation variant | `store.dictation == .device` | `dict-device-49.png` | The mic is a `TextFieldLink`: the system's text input, OS-owned; no waveform, ring or failure states of ours |
| Presentation | `WatchChatPresentation.none` | `chat-reading.png`, `approval-card.png` | Approval card, media / table / code control (Write is not a presentation: see below) |
| Presentation | `.approvalSheet` | `approval-sheet.png` (top), `approval-sheet-buttons.png` (scrolled to Run / Reject / More…) | Run, Reject, More…, close (X) / system dismissal. Full-screen system `.sheet` without the chat bar |
| Presentation | `.approvalOptions` | `approval-options.png` | Allow for This Chat, Always Allow…, Cancel (→ `approvalSheet`), system dismissal. Shown over the sheet, which stays up |
| Presentation | `.alwaysAllowConfirmation` | `approval-always.png` | Always Allow, Cancel (→ `approvalSheet`), system dismissal. Shown over the sheet |
| Presentation | `.questionSheet` | `question-sheet-49.png`, `question-sheet-40.png` | Answer frames (a tap sends at once, the chosen frame breaks apart, then the sheet closes), own answer, close (X). Inline Questions off |
| Presentation | `.approvalMore` | `inline-approval-more-49.png` | Inline Approvals' "…": Allow for This Chat, Always Allow (confirmation), close (X) |
| Presentation | `.phoneHint` | `phone-hint.png` | OK / system dismissal; no transfer is performed |
| Navigation | `.settings` | `settings-49.png`, `settings-40.png`, `settings-picker-49.png`, `settings-chosen-49.png` | Back to `bots`. One row: Dictation (system `Picker`, `.navigationLink` style: Hermes / Apple Watch) and a footer saying where the value came from |
| Dictation setting | `WatchDictationChoice.winner == .phone` | `settings-49.png` | The iPhone's value (`WatchHandoff.dictation`), Apple Watch when none came yet |
| Dictation setting | `.watch` | `settings-chosen-49.png` | Picked on the watch; kept until the iPhone's value changes |
| Scroll | `WatchScrollState.atEnd` | `chat-49.png`, `chat-40.png`, `chat-entry-49.png` | Scroll upward or content growth beyond the threshold. Every chat opens here |
| History | `WatchHistoryStatus.loading` | — (live only; a spinner above the messages) | The newest page arrives → `more` / `complete`; the chat is placed at its end |
| History | `.more` | `history-older-before.png` | The person reaches the top, once per reach (`WatchOlderPaging`: the top has to be left and reached again; a page that arrives while the top is still in view asks for no other), or the content is shorter than the screen (read page by page until it fills it) → `loadingOlder`. A small "Load earlier" button sits above the oldest message as a fallback |
| History | `.loadingOlder` | `top-loading-49.png`, `top-loading-40.png` (small spinner and "Loading earlier messages") | The page arrives → `more`, `complete` or `capped`; a failed read → `olderFailed` |
| History | `.olderFailed` | `top-error-49.png`, `top-error-40.png` | "Couldn't load earlier messages" and Try Again (`loadOlder`) → `loadingOlder`. Nothing is asked again by itself |
| History | `.complete` | `top-start-49.png` | Self-loop; the gateway has nothing older: a small "Start of the conversation" above the first message |
| History | `.capped` | `history-cap.png`, `history-cap-40.png` | `top-cap-49.png`: grey note "Older messages are on your iPhone" with an Open on iPhone button (Handoff to this chat, `WatchOnPhoneSheet`); nothing older is read |
| Scroll | `.moreBelow` | `chat-reading.png` | More than 24 pt below the end; informational (the arrow is now driven by `WatchChromeVisibility`, below) |
| System input | Outside the app's enums (OS-owned `TextFieldLink` input) | `write.png` | Done sends once; Cancel sends nothing |
| Widget | Stateless launcher (no app enum) | `complication.png`, `complication-gallery.png`, `complication-opened.png` | Tap opens the app; no counter, refresh loop or network; the picture is the iPhone's app icon (watch-live.md, Complication) |

There is **no absorbing application state**. The take outcomes `sent` and `cancelled` intentionally retain their identity while showing the normal composer, until another take starts or the chat view disappears. An inactive chat reply continues in the in-memory store after navigation; leaving a chat cancels only its active dictation take.

## Complete transitions: application and navigation

`*` means any state in that region; an unchanged state is an intentional self-loop. The system owns the actual push/pop animation, keyboard and sheet animation.

| State → event → state | Code file and symbol | Effect / guard |
| --- | --- | --- |
| not initialized → plain launch → `noGateway` | Chat — `WatchStore.launch(arguments:)`; States — `WatchAppState.launch(gateways: [])` | `NoGatewayWatchConversationSource`; `WatchRootView.body` shows `WatchNoticeView` instead of the `NavigationStack` |
| gateways from the iPhone → first screen: none → `noGateway`; only `sshOnPhone` → `sshOnly`; any `direct` → `bots` | States — `WatchAppState.launch(gateways:)` | Pure, unit-tested. The running app decides by the **current** gateway instead (next row) |
| `*` → handoff from the iPhone (`WCSession` application context, or the Keychain copy at launch) → none / no gateways → `noGateway`; current over SSH → `sshOnly`; current without cookie or token → `signInExpired`; else `bots` (live source) | Chat — `WatchStore.take(_:)`; UI — `WatchLink`; `WatchVault` | Replaces the source: running replies are cancelled, chat states cleared. The live source then asks `GET /api/auth/me` (`LiveWatchConversationSource.start`) |
| `bots` → Hermes refused the session / Nous token expired → `signInExpired` | Chat — `WatchStore.failed(_:)`; Live — `WatchWire.failure(status:body:)`, `WatchAccount.bearerExpired` | A proxy's or Cloudflare's 401/403 counts as no answer, not as signed out (`GatewayRefusal`) |
| `noGateway` / `sshOnly` → tap anywhere, crown → same | UI — `WatchNoticeView` | No buttons (the unreachable screens have only Try Again) and no navigation title by design; a large text size falls back to a scrolling column (`ViewThatFits`) |
| `noGateway` / `sshOnly` / `unreachable*` → launcher URL → same | UI — `WatchRootView.body.onOpenURL` | Only empties the path; the notice stays |
| launch → DEBUG `empty` → `noGateway`; DEBUG `emptySSH` → `sshOnly` | DEBUG seam — `WatchDemoScreen.appState`; Chat — `WatchStore.launch(arguments:)` | Demo source behind the notice; nothing pushed |
| `bots` → a read of the chosen gateway got no answer → `unreachableTailscale` if `WatchTailnet.isTailnetHost(host)`, else `unreachable` | Chat — `WatchStore.gatewayDidNotAnswer(host:)`, `WatchStore.failed(.unreachable)`; States — `WatchAppState.noAnswer(from:)` | The live source reports it for the session check at start and for the first read of a chat (no answer, a redirect, 502–504, a proxy's refusal); a quiet refresh while a chat is open doesn't |
| `unreachable*` + `idle` → Try Again → `unreachable*` + `trying` | Chat — `WatchStore.tryAgain()`; UI — `WatchNoticeView` | Button shows a spinner and is disabled; a second tap is ignored by the `retryPhase == .idle` guard |
| `unreachable*` + `trying` → `reconnect()` answered → `bots` + `idle` | Chat — `WatchStore.tryAgain()` task | Bots list returns with the source's bots |
| `unreachable*` + `trying` → `reconnect()` didn't answer → same screen + `idle` | Chat — `WatchStore.tryAgain()` task | No extra alert; the screen already says what's wrong |
| `noGateway` / `sshOnly` / `bots` → Try Again → same | Chat — `WatchStore.tryAgain()` guard | Only the unreachable screens have the button; the guard keeps the rule in the store |
| launch → DEBUG `unreachable` → `unreachable`; DEBUG `unreachableTailscale` → `unreachableTailscale` | DEBUG seam — `WatchDemoScreen.host`, `.appState` (through `WatchAppState.noAnswer(from:)` with `hermes.example.com` / `studio.tail1234.ts.net`) | Demo source behind it: Try Again answers after 1 s and shows the demo bots |
| launch → DEBUG `bots` / any chat screen → `bots` + route `bots` | DEBUG seam — `WatchDemoScreen`; UI — `WatchRootView.botsList` | Demo source, empty path; the old `signin` value is unknown now and launches like a plain launch |
| route `bots` → bot row tap → `chat(botID,title)` | UI — `WatchRootView.body` NavigationLink | Opens that bot's main fixture chat, not a thread or a new chat |
| route `chat` → Thread line tap → `thread(threadID,title)` | UI — `WatchChatView.messageView(_:)`, root destination's `open` closure | Appends thread route; reuses renderer and its separate source conversation |
| route `thread` → Back → previous `chat` | UI — `WatchRootView.body` NavigationStack binding | System pops path; `WatchChatView.onDisappear` cancels dictation and lets the chat's messages go (`WatchStore.close`) |
| route `chat` → Back → `bots` | UI — `WatchRootView.body` NavigationStack binding | Only a thread can be stacked on a chat |
| app / route `*` → valid launcher URL → route `bots` (app state unchanged) | UI — `WatchRootView.body.onOpenURL` | Requires scheme `hermeshq-watch`, host `bots`; empties the path |
| app / route `*` → unrelated URL → same | UI — `WatchRootView.body.onOpenURL` | Guard rejects it |
| app / route `*` → process relaunch → the last handoff in the watch's Keychain (`WatchVault`), else `noGateway` | UI — `HermesWatchApp`, `WatchStore.launch(arguments:)` | With a DEBUG screen argument the demo data resets; DEBUG `-WatchHandoff <base64>` stands in for the iPhone (fixture checks) |
| launch → DEBUG `chat` / `details` → `chat(atlas)` | UI — `WatchRootView.body.onAppear` | `details` also requests real message scrolling |
| launch → DEBUG `thread` → `chat(atlas)` then `thread(weekend-thread)` | UI — `WatchRootView.body.onAppear` | Actual navigation destination, not a separate screenshot view |
| launch → DEBUG `approval` → `chat(nova)` + awaiting approval | UI — `WatchRootView.body.onAppear`; Chat — `state(in:)` | Existing fixture request |
| launch → DEBUG `working` / `streaming` → `chat(scout)` + working | UI — `WatchRootView.body.onAppear`; Chat — `startReply(to:in:)` | Finite simulated stream; this DEBUG seam is the only way to start a reply without sending text (the "Simulate reply" menu item is gone) |
| initialized path → repeated DEBUG appearance → same | UI — `WatchRootView.body.onAppear` | Nonempty-path guard prevents repeated pushes |

## Complete transitions: chat and demo data

`WatchStore.state(in:)` projects pending fixture approval when there is no busy state. A new conversation begins idle; Nova begins awaiting approval. These are **per-conversation** states, so different chats can run independently.

| State → event → state | Code file and symbol | Effect / guard |
| --- | --- | --- |
| uninitialized conversation → source read → `idle` or `awaitingApproval` | Chat — `WatchStore.state(in:)` | Busy dictionary first, otherwise `WatchMessage.approval` projection |
| `idle` → nonempty typed / transcribed send → `working` | Chat — `WatchStore.send(_:in:)`, `startReply(to:in:)` | Adds user message; source promotes activity; starts one task |
| `idle` → direct demo reply request → `working` | Chat — `WatchStore.startReply(to:in:)` | DEBUG-only seam; no UI control calls it; no additional user message |
| `idle` → empty/whitespace send → `idle` | Chat — `WatchStore.send(_:in:)` | No message, task or haptic |
| `working`, `streaming`, `awaitingApproval` → Send / start reply → same | Chat — `WatchStore.send(_:in:)`, `startReply(to:in:)` | Idle-only guard; no bypass of approval, no concurrent send in one chat |
| `working` → three-second demo delay / first delta → `streaming` | Fixtures — `DemoWatchConversationSource.reply(to:in:)`; Chat — `WatchStore.startReply(to:in:)` | Source yields first cumulative snapshot; store uses one reply ID |
| `streaming` → next word → `streaming` | Fixtures — `reply(to:in:)`; Chat — `startReply(to:in:)`; Fixtures — `appendReply(_:in:)` | Replaces the same reply ID, bumps the revision; the view renders it through `WatchMessageFormatter.displayMarkdown`, so an unclosed `**`, `*`, `_`, `~~` or backtick is hidden until its pair arrives (`streaming.png`); demo source owns the 90 ms word delay |
| `streaming` → final word settled → `idle` | Chat — `WatchStore.startReply(to:in:)` | Releases task and requests WatchKit `.success` haptic |
| `working` / `streaming` → task cancellation or thrown error → `idle` | Chat — `WatchStore.startReply(to:in:)` catch | Releases task; no success haptic; no network-error UI in this demo |
| `awaitingApproval` → Run / Reject / Allow for This Chat / confirmed Always Allow (all in the sheet) → `idle` | Chat — `WatchStore.approve(_:in:)`; Fixtures — `approve(_:in:)` | Removes pending approval and replaces it with a local decision receipt; runs nothing |
| `idle` after approval resolved → repeated approval choice → `idle` | Fixtures — `DemoWatchConversationSource.approve(_:in:)` | No pending row, so no change |
| any chat state → appear → same chat state | Chat — `WatchStore.markRead(_:)`; Fixtures — `markRead(_:)` | Clears badge and promotes that bot to the top of the roster |
| any chat state → Back / navigate away → same chat state | Chat — store-owned task in `startReply(to:in:)` | Reply continues locally; dictation cancellation is separate |
| main or thread content → send / delta in another conversation → same content | Fixtures — `send(_:in:)`, `appendReply(_:in:)` | Dictionary keys isolate main and thread messages; initial thread counts remain demo metadata |

## Complete transitions: dictation

`WatchDictation.Phase` makes listening and silence countdown distinct. Applies to Hermes dictation (`store.dictation == .hermes`). The engine is `RecordingWatchDictationEngine` with a gateway (microphone level every 0.1 s through `WatchSilenceDetector`, the take posted to `POST /api/audio/transcribe`), `DemoWatchDictationEngine` in the demo (simulated levels and transcript).

| State → event → state | Code file and symbol | Effect / guard |
| --- | --- | --- |
| not initialized → view/model init → `idle` | Dictation — `WatchDictation.phase` | No task or callback |
| `idle` / `cancelled` / `sent` → Mic → `listening` | UI — `WatchChatView.composer(scrollToBottom:)`; Dictation — `start(engine:send:)`; Store — `dictationEngine(for:)` | Invalidates previous generation via `cancel()`, clears a shown failure, resets the waveform, stores callback, runs `engine.prepare()` (permission, recorder: the microphone records at once) then the event stream; `engine.verify()` runs alongside and never holds the recording back |
| `listening` → `prepare()` throws → `cancelled` + failure | Dictation — `start` → `fail(_:token:)`; Engine — `RecordingWatchDictationEngine.prepare()` | Microphone refused → Microphone Access Is Off; recorder won't start → Voice Recording Failed. The gateway's `stt.enabled: false` (`GET /api/config`, asked for at most 2 s while the microphone already records, unknown = on) is `verify()` throwing: the take is stopped, its file deleted → Voice Unavailable |
| `listening` → waiting event (no speech yet) → `listening` | Dictation — event loop; Audio — `WatchSilenceDetector.feed` | Level drawn; nothing counts down before the first word |
| `listening` → no speech for 8 s → `cancelled` + No Speech Detected | Dictation — event loop `.noSpeech` → `fail`; Audio — `WatchSilenceDetector.noSpeechLimit` | The recording is deleted (`engine.stop()`) |
| any active take → programmatic `start` → `cancelled` then `listening` | Dictation — `start(send:)`, `cancel()` | Synchronous cleanup outcome is transient; old completion cannot send |
| `listening` → speech event → `listening` | Dictation — `start(engine:send:)` event loop; Audio abstraction — `WatchSilenceCountdown.apply(_:)` | Pushes the level into `levels` (the waveform, newest on the right) and resets silence to zero |
| `listening` → silence event → `countingDown` | Dictation — `start(send:)` event loop | Starts the ring (1.5 s grace, then 2.5 s fill) |
| `countingDown` → silence below 4 s → `countingDown` | Dictation — `start(send:)`; Audio abstraction — `WatchSilenceCountdown` | Accumulates nonnegative elapsed silence; progress clamped to 0...1 |
| `countingDown` → renewed speech → `listening` | Dictation — `start(send:)` event loop | Resets ring completely |
| `countingDown` → accumulated silence reaches 4 s → `transcribing` | Dictation — event loop → `finish()` | Cancels level stream; stops the recorder and posts the take once (`engine.transcribe()`) |
| `listening` / `countingDown` → up-arrow Send (prominent glass, ring = silence countdown) → `transcribing` | UI — `composer`; Dictation — `finish()` | Same path as auto-send. The bubble shows only the waveform; the "Sending after silence…" and "Demo · no audio" captions are gone |
| `transcribing` → transcript succeeds → `sent` | Dictation — `finish()` task | Clears callback/task before invoking callback once; UI sends the words as an ordinary message into the same conversation |
| `listening` / `countingDown` / `transcribing` → X → `cancelled` | UI — `composer`; Dictation — `cancel()` | Cancels task, increments generation, discards callback, removes bubble; sends nothing |
| any phase → chat disappears / Back → `cancelled` | UI — `WatchChatView.body.onDisappear`; Dictation — `cancel()` | Cleanup also applies to an idle/sent model being discarded |
| `transcribing` → transcription throws → `cancelled` + failure | Dictation — `finish()` catch → `fail(_:token:)`; Wire — `WatchSpeechWire.transcript(_:status:)` | Empty transcript → No Speech Detected; `STT is disabled` → Voice Unavailable; Hermes' 401/403 → Sign-in expired; no answer / proxy → Voice Transcription Failed (couldn't reach); other `detail` shown. Cancellation shows nothing |
| any phase → stale generation / cancelled task completion → same | Dictation — token and `Task.isCancelled` guards in `start` and `finish` | No late send or resurrection |
| `idle` / `transcribing` / `cancelled` / `sent` → `finish()` again → same | Dictation — `finish()` guard | Exactly-once admission |
| `listening` / `countingDown` → engine ends before enough silence → `transcribing` | Dictation — event loop exhaustion → `finish()` | The recorder ends a take at 60 s (`RecordingWatchDictationEngine.longest`); what was said is sent |
| `cancelled` / `sent` → no event → same | Dictation — retained outcome | Intentionally quiescent take outcome, not a dead end; next Mic starts another take |

## Complete transitions: presentations and scrolling

The presentation enum prevents independent booleans from showing competing sheets. Computed facade setters and `presenting(_:)` are adapters into that enum. A late dismissal resets only its own currently presented value.

| State → event → state | Code file and symbol | Effect / guard |
| --- | --- | --- |
| presentation `none` → keyboard button → OS text input (no app state) | UI — `WatchChatView.composer(scrollToBottom:)`, `TextFieldLink` | The system input opens at once; the app has no intermediate Write screen, draft or presentation case |
| OS text input → Done with text → presentation `none` + chat `working` | UI — `TextFieldLink` `onSubmit`; Chat — `store.send(_:in:)` | Sends once and requests bottom scroll; whitespace-only text is dropped by the store |
| OS text input → Cancel / dismissal → presentation `none` | UI — `TextFieldLink` (no callback) | Sends nothing |
| `none` → avatar tap → bot menu sheet (`WatchBotMenuPhase.menu`) | UI — `WatchChatView.botMenu`, `WatchBotMenuView` (`watch.chat.avatar`) | Small portrait, name, Model row, Thinking row; reads the bot's chat settings through the iPhone on open |
| bot menu `menu` → Thinking row → `gauge` | UI — `WatchBotMenuView.open()`; `WatchBotMenuPhase.openingGauge(levels:)` | Only when the model has levels; the row's small arc grows into the full-screen gauge (`matchedGeometryEffect`) |
| `gauge` → finger on the arc / Crown / VoiceOver adjust → same, other level | UI — `WatchThinkingGauge.select(_:)`; `WatchGaugeArc`, `WatchGaugeHaptic.step` | Lights controls from Off up to the level, runs the light along the path, one haptic per level (stronger from High up, three taps at the top, a down tap into Off) |
| `gauge` → check → `menu` + save | UI — `WatchBotMenuView.accept()`; Phone — `store.applyChatSettings` | `.success` haptic only if the level changed; the Thinking row shows the new value with a spinner until the iPhone answers; a failure shows the reason in orange |
| `gauge` → Back → `menu` | UI — `WatchBotMenuView.close()` | Nothing saved |
| `menu` → Model row → model list → pick → `menu` + save | UI — `WatchModelList`, `WatchBotMenuView.pick(_:)` | Only the models starred on the iPhone (plus the chat's own); the level is kept or moved to the nearest one the new model takes |
| launch → DEBUG `botMenu` / `thinkingGauge` → `chat(atlas)` + menu sheet (gauge) | UI — `WatchRootView.body.onAppear` | `-WatchThinking <level>` sets the starting level; `-WatchGaugeDemo` walks the gauge Off → top → down → middle and keeps it (the simulator has no Crown) |
| `none` → tap approval card → `approvalSheet` | UI — `WatchChatView.approvalCard(_:)` (`watch.approval.card`) | Only while a request is pending; the card has no decision buttons |
| `approvalSheet` → Run / Reject → `none` + chat idle | UI — `approvalSheet(_:)`, `decide(_:)`; Chat — `approve(_:in:)` | Sheet closes, the card is replaced by a receipt line, the chat scrolls clear of the bar. Demo decision only |
| `approvalSheet` → close (X) / swipe-away → `none`, chat stays `awaitingApproval` | UI — sheet binding in `WatchChatView.body`; `WatchChatPresentation.dismissing(_:)` | No decision; the card remains (`approval-dismissed.png`) |
| `approvalSheet` → More… → `approvalOptions` | UI — `approvalSheet(_:)` | No decision yet; the sheet stays visible because `isApprovalSheet` covers the dialogs |
| `approvalOptions` → Allow for This Chat → `none` + chat idle | UI — More dialog; `decide(_:)` | Demo decision only |
| `approvalOptions` → Always Allow… → `alwaysAllowConfirmation` | UI — More dialog Task | 500 ms handoff between dialogs, no permission yet; skipped if the sheet was closed meanwhile |
| `approvalOptions` / `alwaysAllowConfirmation` → Cancel / dismissal → `approvalSheet` | UI — `presenting(_:)`, `WatchChatPresentation.dismissing(_:)` | Back to the sheet with the request still pending |
| `alwaysAllowConfirmation` → Always Allow → `none` + chat idle | UI — Always Allow dialog; `decide(_:)` | Confirmed local receipt only |
| pending request disappears while the sheet is open → `none` | UI — sheet binding requires `pendingApproval(in:)` | A production source's remote resolution would close the sheet the same way |
| `none` → table / code / image tap → `phoneHint` | UI — `messageView(_:)`, computed `phoneHint` | Explains manual iPhone opening; no handoff implementation |
| `phoneHint` → OK → `none` | UI — alert, `presenting(_:)` | Dismiss only |
| `phoneHint` → system dismissal → `none` | UI — `presenting(_:)` | Outgoing dismissal cannot clear a different current presentation (`dismissing(_:)` ignores it) |
| presentation `none` → normal transcript scroll / reply delta → `none` | UI — `WatchChatView.body` | No modal side effect |
| scroll uninitialized → view init → `atEnd` | UI — `scrollState` | Re-evaluated by actual geometry on first layout |
| `atEnd` → scroll up / content grows more than 24 pt beyond the end (`endSlack`) → `moreBelow` | UI — `onScrollGeometryChange` | Informational |
| `moreBelow` → geometry within 24 pt of the end → `atEnd` | UI — `onScrollGeometryChange` | Informational |
| arrow tap → scroll to the end | UI — arrow overlay in `WatchChatView.body`, `ScrollPosition.scrollTo(edge: .bottom)` | The transcript's 14 pt bottom padding keeps the last message above the bar; arriving at the end brings the controls back (`WatchChromeVisibility.reachedBottom()`) |
| chat `working` / `streaming` → reply grows → geometry-derived state | UI — `onChange` of the last message text, `.defaultScrollAnchor(.bottom, for: .sizeChanges)` | Follows the reply to the end while it is being written |
| route `chat` appears → `atEnd` | UI — `ScrollPosition(edge: .bottom)`, `.defaultScrollAnchor(.bottom, for: .initialOffset)`, `onAppear` → `scrollRequest` | The end once rows have their real heights (asked for at once, again on each layout change until reached: `followEnd()`); DEBUG `details` / `historyCap` place the chat themselves (`demoScroll()`) |
| route `chat` appears with its messages already in (restored from the cache) → `atEnd` | UI — `followEnd()`, `scrolled(_:_:)`, `holdOlderPage(_:_:)`, `WatchEndFollow` | The rows get their real heights (2 150 → 8 519 pt in the heavy test chat) while the chat is still flying in and its view still grows (151 → 257 pt on the 49 mm Ultra 3 as the bars come in). The ask of the height change glides inside the flight and ends short of the end (304 pt), and no height change follows. So while the end is asked for and not reached (`remaining` ≥ 4 pt), a sample whose content height **or view height** changed asks again (`WatchEndFollow.step` → `scrollAgain`), until the end is in to the point (< 1 pt: `WatchEndFollow.step` → `done` → `settled`; a rest short of it by under 4 pt with nothing changing is asked for twice more, then accepted). The chrome's own "at the end" stays at 4 pt. Dropped by the person's first touch (`.interacting`) and not taken while an older page is held, so a person who scrolled up before the fresh page joins is not moved. Test: `WatchEndFollowTests` |
| history `loading` → first page → `more` / `complete` + `atEnd` | Live — `LiveWatchConversationSource.loadLatest`; UI — `onChange` of `history == .loading` | A live chat opens empty and is placed at its end when the page arrives |
| either scroll state → new last message → `atEnd` if it was `atEnd` | UI — `onChange` of the last message id | A refresh or reply is followed only while the person is at the end |
| history `more` → the person scrolls within 60 pt of the top → `loadingOlder` | UI — `onScrollGeometryChange` → `nearTopChanged(_:)` → `WatchOlderPaging.topChanged`, guard `settled`; Store — `loadOlder(in:)`; Live/Demo — `loadOlder(in:)` | Never on the first layout (`settled` is set once the chat is at its end with its messages in: `scrolled(_:_:)` while `ScrollTracker.followEnd`). One page per reach of the top |
| `loadingOlder` → page arrives → `more` / `complete` / `capped`, scroll position kept | Live/Demo — `WatchHistory.takeOlder`; UI — `holdOlderPage(_:_:)` | Each height change above moves the offset by the same amount (`ScrollPosition.scrollTo(y:)`), so the messages on screen don't move (`history-older-sheet.png`) |
| `capped` → scroll to the top → `capped` | UI — `nearTopChanged` guard | Self-loop; the note stays, nothing is read |
| `bots` (carousel) → centred on the last element, Settings → tap → route `settings` | UI — `WatchCarousel.settingsID`, `centeredIsSettings`, `WatchRootView.carouselList`, `WatchSettingsView` | The element is the carousel's last row (once, in All Gateways too): a round gear, centred with its caption as one block in all the room between the header (4 pt clear) and the bottom edge (`WatchCarousel.settledSettings`), name "Settings". Centred, `showsSideButtons` is false (keyboard and microphone stay out); no badge. `settings-item-49.png`, `settings-item-40.png`. DEBUG `-WatchCarouselAt settings` rests on it; `settings` opens Settings at launch |
| `bots` (list) → tap a tile → chat; tap the last tile → route `settings` | UI — `WatchBotsListView` (`WatchRootView.botsList`) | Bots View › List (`WatchLocalSettings.botsView`): a plain scrolling list, no growing, no keyboard or microphone; the chat opens with the plain fade (`simpleTransition`). `list-49.png`, `list-40.png`, `list-bottom-49.png`. DEBUG `-WatchBotsView list`, `-WatchListScroll bottom` |
| Bots View `carousel` ⇄ `list` | Store — `WatchStore.setBotsView(_:)`; UI — Settings › Bots View | Kept in the watch's defaults (`watch.settings`, `botsView`; missing or unknown: carousel). The bots screen follows when Settings is left (`settings-toggle-49.png`) |
| dictation `phone` → pick in Settings → `watch` | Store — `WatchStore.chooseDictation(_:)`; `WatchDictationChoice.choose(_:)` | Saved in the watch's defaults (`watch.dictation.choice`) |
| dictation `watch` → handoff with a different iPhone value → `phone` | Store — `WatchStore.take(_:)` → `WatchDictationChoice.phoneSent(_:)` | The same value again is a self-loop; the first value ever from the iPhone doesn't undo an earlier pick on the watch |
| route `chat` → Back / another chat → messages let go | Store — `close(_:)`; Live/Demo — `close(_:)` | Only the chat on screen is in memory; coming back reads the newest 30 again |
| either scroll state → typed / transcribed Send → geometry-derived state | UI — `TextFieldLink` `onSubmit`, dictation callback, `scrollRequest.onChange` | Requests the end at once and again on each layout change until the view is at the end (`followEnd()`; no fixed wait) |
| either scroll state → active dictation phase change → geometry-derived state | UI — `dictation.phase.onChange` | Keeps full waveform/countdown/transcribing bubble above composer |
| either scroll state → DEBUG details → geometry-derived state | UI — `WatchChatView.demoScroll()` | The table/code message at the top after 500 ms |

## Chat controls while scrolling (`WatchChromeVisibility`)

`HermesKit/Watch/WatchState.swift` — `WatchChromeVisibility` (phases `shown`, `hiding`, `hidden`, `arrow`, `arrowLeaving`; `locked`) and `WatchScrollDirectionDetector` (8 pt hysteresis); UI — `WatchChatView.scrolled(_:_:)`, `chromeEvent(_:)`. A chat opens `shown`. The clock is the system's and cannot be hidden: it stays. In a thread the system's Back stays too (only the bottom bar slides). With Reduce Motion the controls fade (0.2 s) instead of sliding (spring, 0.3 s).

| State → event → state | Code | Effect / guard |
| --- | --- | --- |
| `shown` → the person scrolls up ≥ 8 pt → `hiding` | `scrolledUp()` | Bottom bar slides down, Back slides up. Only the person's movement counts: not `.animating` scrolls, an older page arriving, content growth or a resized view (`WatchScrollSample.isPersonScroll`: the bars sliding in as the chat lands move `y` while the end stays put), the chat being placed, a rubber-band bounce past the end |
| `hiding` → 0.32 s → `hidden`, or `shown` if the end is under it | `settled(atBottom:)` | The arrow may not come before this: bar and arrow are never visible together |
| `hidden` → scroll down ≥ 8 pt (not at the end) → `arrow` | `scrolledDown()` | A small glass arrow rises from the bottom edge, alone |
| `hidden` → tap on text or empty space → `shown` | `tapped()` | Back (top left) and the bottom bar return together (`scrolled-tap-49.png`); both follow the one flag `backVisible == barsVisible`. A tap on a button, card or thread link goes to that control, not here |
| `arrow` → scroll up → `hidden` | `scrolledUp()` | The arrow slides down |
| `arrow` → tap on text or empty space → `arrowLeaving` → `shown` | `tapped()` | The arrow leaves first, then Back and the bar return together |
| `arrow` → arrow tap or scrolling reaches the end (< 4 pt) → `arrowLeaving` → 0.32 s → `shown` | `reachedBottom()`, `settled(atBottom:)` | The arrow leaves first, then the bar and Back return (`scroll-49.mp4`: no frame has both) |
| `hidden` → reaches the end → `shown` | `reachedBottom()` | Bar returns at once |
| any → dictation active / any presentation (approval sheet, alert) / failure alert → `locked` | `setLocked(_:)` | Hidden controls come back (via `arrowLeaving` if the arrow is up); scrolling no longer hides them until unlocked |
| any → Back (button or swipe) → `shown` | `leaving()` | v8: the controls are in place at once, the arrow gone. Before, Back from a chat read upward left the carousel without its keyboard and microphone and with a portrait grown into their room: the bar's face reported its global frame with the 90 pt slide-out offset in it, and the carousel measures its buttons, its portrait size (`settledPortrait`) and Back's flight from that frame. The face now reports where it rests (`WatchChromeVisibility.restingY`, `barPart(lift:)`), so a bar slid out never moves the carousel (`back-scrolled-49.mp4`) |

## Scrolling with the finger (`WatchEndFollow.touching`, `WatchLandingReports`, `WatchScrollGate`, `WatchSwapHold`, `WatchBackSwipe.Intent`)

#1149 scroll, from a real Ultra 1 on watchOS 26.6 with a long chat of tables and code: the scrolling stuttered, the content did
not follow the finger (it moved once the finger lifted), and a small move sent the scroll bar almost to the top and then
suddenly to the bottom. Measured on the 49 mm simulator in Release with the seams (heavy chat, 30 messages of 3,000–10,000
characters, 25,800 pt of content; `-WatchScrollLog` prints one line per scroll sample, finger event and scroll request with
the body counters; `axe touch` with a contact token drives a real finger, one move every 60 ms):

| Symptom | Cause, from the log | Fix |
| --- | --- | --- |
| Stutter; content frozen under the finger | The first 8 pt of a scroll up hides the bars, which slide for 0.3 s. Each bar part reports its frame (`barPart` → `WatchChatStage.landing`) on every frame of the slide; the root keeps them in `@State`, so each report built the root and the chat again: 41 chat and 14 root bodies in a 4 s drag, 18 per slide, each one laying out all the text again (main thread: `StyledTextLayoutEngine`, `NSStringDrawingEngine`, 3.1 of 4.3 s sampled; own code 8 ms). Stalls of 800 ms and 746 ms with the host busy, 30–130 ms with it idle. With the bars' events switched off the same drag costs 2 chat and 0 root bodies | `WatchLandingReports`: while the chat is in its place (`stage.placed`, not flying) a report waits 120 ms for the frames to stop and goes once; during the entry and exit flights reports still go at once |
| Content moves once the finger lifts | The stalls above: the main thread is busy for the length of a slide, so the drag is not read | same |
| Scroll bar to the top, then to the bottom | Rows of long messages show 8 lines of plain text (`WatchRichPending`) until their parse is done, then take their real height. Measured with `-WatchParseDelay 5000` (a slow watch): the content grew 4,365 → 25,827 pt while the finger was down, the scroll view does not keep the bottom while it is dragged or once the person is away from it (`.defaultScrollAnchor(.bottom, for: .sizeChanges)` only follows an offset at the end), and the chat stayed at y = 4,022: in the middle of the history, the bar at 15 % | `WatchScrollGate`: a parsed message waits to replace its placeholder until nothing touches the scroll view (`tracking`, `interacting`, `decelerating`); `WatchSwapHold`: a height change that a swap caused, with the person away from the end, no ask for the end and no finger, moves the offset by the growth (`scrollTo(y:)`), so what is on screen stays |
| A touch fights the end | `followEnd()` scrolled to the end for every automatic ask (a reply growing, a card turning into a receipt) even while the person was dragging or reading above the end; the ask was dropped only when the scroll view reported `interacting`, after the touch had moved | `WatchEndFollow.touching`: a touch (any phase but `idle`/`animating`) drops the ask at once, no ask is taken and no sample calls for another scroll while it lasts; `ScrollTracker.away` (set by the person's scroll up, cleared at the end or by a message the person sends): automatic asks do nothing while they are away |
| A scroll turns into Back | The chat's `DragGesture` took any later sample whose width passed twice the height, so a scroll that drifted sideways could start the swipe | `WatchBackSwipe.Intent`: decided once by the first movement of the touch (≥ 24 pt): to the right and more than twice as wide as tall is a swipe; any other touch, or one the scroll view has taken (`interacting`), is never one for the rest of it. In the simulator a vertical drag never reaches the simultaneous gesture at all (only the scroll view's `interacting` is reported), so it does not delay the scrolling |

The ask for the end, the end after a send, the open from the cache, the one older page per reach of the top, the bars' hiding and
the crown after Back are as before; `WatchChatScrollTests` and `WatchEndFollowTests` hold them.

## Pure projections, external states and deliberate gaps

- `WatchMessageBlock.text` and `.onPhone` are pure formatter outputs, not asynchronous application states. `WatchMessageFormatter.blocks(_:)` folds fenced code and tables; prose remains text. `chat-table.png`, `chat-code.png` show the folded outputs. `WatchAttachment.image` / `.file` similarly describe content, not a media-loading lifecycle; images are bundled.
- Widget `OpenHQProvider` has one static timeline entry and `.never` refresh. Placeholder, gallery snapshot and face rendering are WidgetKit-owned presentations, not an app connection state. The circular complication and a real tap were exercised; the app opened its bots list. A direct simulator `openurl` attempt was rejected by the watch simulator's LaunchServices, so the real complication tap, not that unsupported shortcut, is the launcher evidence.
- System keyboard/dictation choices **inside the system `TextFieldLink` input** and clock-face editing are OS-owned states. They are not falsely modeled as app-controlled states. With Dictation set to Hermes the app's microphone never opens system dictation; set to Apple Watch it opens exactly that input (watchOS has no Speech framework).
- Phase two (docs/watch-live.md): the live source reads over HTTP only. A live reply is not streamed word by word: the
  gateway streams only over its WebSocket, which a watch app can't open (TN3135), so `LiveWatchConversationSource.reply`
  reads the chat every 1.5 s and yields whole answers (`working` → `streaming` on the first answer → `idle` when no turn
  runs). Sending goes through the iPhone (`WatchRelay`); with the iPhone out of reach the chat gets a grey note ("Not
  sent. Keep your iPhone nearby and try again.", `WatchMessage.note`) and returns to `idle`. Live approvals are not
  shown: requests arrive over the WebSocket only, and the HTTP answer route needs a push's action token, so
  `awaitingApproval` is reached only by the demo source. Media loading and transcription errors are still not modelled.
- There is no gateway switcher on the watch yet, so the unreachable screens have no "switch gateway" button: Try Again is the only way out besides relaunching.
- The current `sent` callback is admitted only in an idle chat. The UI disables normal input while working/streaming or awaiting approval. No queue, stop button or remote approval race is claimed.
- Pending approval has no automatic exit in the demo; all user choice exits remain available. A production source must supply expiry and cross-client resolution events.
## Swipe right = Back (`WatchBackSwipe`)

A chat opened from the bots list is the stack's root content with its own flight, so the system's swipe-back has nothing to pop. `WatchChatView` has a simultaneous `DragGesture(minimumDistance: 24, coordinateSpace: .global)` (screen coordinates: the chat moves with the finger, so its own space would chase it). It needs no start at the edge and no sheet may be up. A thread is pushed by the system and keeps the system's swipe-back (`stage.back == nil`).

v8: the chat follows the finger to the right (`WatchBackSwipe.Drag`, owned by `WatchRootView`, `swipeMoved` / `swipeEnded`); before, the swipe ran the Back button's flight and the chat left upward. The Back button keeps the flight.

| Phase → event → phase | Code | Effect / guard |
| --- | --- | --- |
| `idle` → drag clearly to the right (`isBack`: > 40 pt, more than twice the height) → `tracking` | `moved(width:height:)` | The chat (on black, its toolbar Back with it: `stage.swipeOffset`) is drawn `offset` points right; the bots list shows behind it, settled on this bot (big portrait, name; the carousel's keyboard and microphone only where the chat has uncovered them, a mask). Vertical drags stay the transcript's |
| `tracking` → finger moves → `tracking` | `moved` | Follows the finger, never left of its place |
| `tracking` → lift past ⅓ of the screen width, or a flick heading past ⅔ → `finishing` | `ended(width:predictedWidth:screenWidth:)` | `.click`, dictation cancelled; the order is reconciled and the carousel set on the bot (as Back does); the chat slides out to the right (spring 0.28 s), then `entry = .list` with no flight: the portrait is already in its place (`swipe-back-49.mp4`) |
| `tracking` → lift short of it → `returning` → `idle` | `ended`, `settled()` | The chat slides back into place (`swipe-cancel-49.mp4`) |
| Reduce Motion | `WatchChatView` gesture | No following: a swipe past `isBack` runs `goBack()`, Back's fade |

The bar's frames are not recorded while the chat is moved sideways (they would carry the offset, and the carousel places its buttons from them).

## Digital Crown owner (`WatchCrownKeeper`)

The crown turns the scroll view of the screen in front: the carousel or the list (`WatchCarousel.ownsCrown`), a chat or
a thread (`WatchCrownKeeper.chatOwns`: placed, nothing pushed over it, no sheet up). On watchOS a scroll view gets the
crown as the screen's default focus, when it appears or when a sheet over it closes. Once something else has taken it,
asking for it back does nothing (v8, measured in the 49 mm simulator with real crown events from SimulatorKit's
`IndigoHIDMessageForDigitalCrownEvent`): the chat opened over the carousel took it, and after Back `carouselFocused = true`
(the v5 fix) left it `false` and the crown turned nothing; `resetFocus` with `.prefersDefaultFocus`, a short `.disabled`
or `.scrollDisabled` did not move it either, and `.focusable()` on the scroll view took the focus but the crown then
scrolled nothing. What works is a new scroll view: `WatchCrownKeeper.identity` is the scroll view's `.id`, and a new
value makes a new one, which gets the default focus (from the thief, or from nobody), at the same place (the carousel
and list by their `ScrollPosition`, the chat by its last offset).

| From | Event | Guard | To | Code |
| --- | --- | --- | --- | --- |
| holds the crown | something else takes it (`@FocusState` false) | — | lost | `focusChanged(false)` |
| lost | Back from a chat lands (`ownsCrown` turns true) | `held` | new carousel / list now, again after 0.35 s if still lost | `WatchRootView.takeCrown` → `renewIfLost` |
| lost (chat) | 0.45 s after the loss, 0.15 s after a tap on a message, 0.45 s after the chat is in front again | `chatOwns` (no sheet: `WatchCrownSheets.open == 0`, no own presentation, no bot menu, no thread over it) | new transcript at the same offset | `WatchChatView.keepCrown` |
| lost | a sheet is up | sheets > 0 | lost (the sheet holds the crown and gives it back as it closes) | — |
| new scroll view still without the crown | any check | `renewed` | no second try (no loop) until it holds the crown again | `renewIfLost` |

Evidence (DEBUG `-WatchFocusLog`: a `FOCUS` line with every owner's state at each change; `-WatchBackDemo`: opens the
centred bot's chat, goes Back and writes the state a second later; `-WatchFocusThief`: a tap on a message puts a tiny
scroll view under the transcript, which takes the crown the way the chat takes it from the carousel;
`-WatchCrownKeeperOff`: the keeper does nothing). Same build, 49 mm: Back with the keeper off → `carouselFocused=false`,
holder none, the crown leaves the carousel on Atlas; keeper on → `carousel renewed`, `carousel focused` 22 ms later, the
crown moves to Nova. Tap on a message with the thief and the keeper off → holder `thief`, the crown leaves the message
where it was; keeper on → `chat renewed` 156 ms after the loss, `chat focused`, the message stays at its place and the
crown scrolls it. A table sheet: no renewal while it is up, the chat holds the crown again as it closes. The real
watch's thief under a tap on a plain message was not reproduced in the simulator (there the tap keeps the crown); the
keeper takes the crown back whatever took it, while the chat is in front.
