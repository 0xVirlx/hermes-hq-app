# Sessions investigation (base ac3f02c3f)

## Needs you — before editing

- `SessionView.tsx:20–32` classifies attention/waiting first. `ChatDirectory.tsx:288,325,412,679,694`, `OtherSessions.tsx:200,360` and `BotChats.tsx:174` combine raw `Thread.prompts.length` with the shared attention set. `ChatDirectory.tsx:679` additionally trusts project-row `status === needs_input`.
- `BotChats.tsx:22–51` already checks stored card choices, readonly state, decisions/dismissals and expiry. Sessions **does use this rule** via `useAttention`; it is not a missing BotChats integration. However `needsChoice` returns **Infinity for any prompt before checking readonly/archived**. Thus a retained, expired live request remains Needs you indefinitely, even when its card disables Submit (`Prompts.tsx:54–73`). The raw `.prompts.length` checks would bypass an expiry fix in the hook as well.
- RED fixture: a fictional live clarify with a 30-second explicit gateway deadline; advance the renderer clock 31 seconds without a settle frame. Sessions retains the Needs you group. Confirmed assertion failure in `sessions-needs-you.spec.ts` on the unmodified base renderer.
- `shared/messages.ts:869–897` adds requests and removes exact settled/cancelled IDs; `:865` clears prompts on completed turns. `store.ts:1915–1932` restores snapshot prompts and prior deadlines. These are control records, not natural-language question detection. No prose-ending heuristic should be added.
- Candidate exclusions: `shared/chatCards.ts:1091` excludes pending/stopped message cards; `:1007–1012` makes context-held/unrecognized completed clarify results readonly. Explicit timed-out unanswered **stored** questions may offer a late answer, so they must not be blindly removed. Process/push notices alone are not a pending request.
- This reproduces a real stale-source class, not the owner's exact remote-gateway record. No private gateway chats/logs were read, so its precise historical trigger remains unproven.

## Main Bot Chat — before editing

Native v1 clearly excludes main Bot Chats:
- Pinned native revision `96104daf`, `HermesKit/Model/RosterSessions.swift:329–335`: “Bot Chats never show on Sessions”; excludes hidden/reserved Bot Chat/group/tile plumbing, with an explicit OpenClaw-main exception.
- `HermesKit/Store/SessionStore.swift:2570–2572,2590–2604` applies this exclusion to recent, cron, messaging and archived pools. `SessionStore+View.swift:625` excludes them from listed rows.
- Current origin/main has the same rules. v2 iPhone/iPad uses this native tree via `scripts/workspace.py` and its phone Sessions overlays, not Electron's AllChats. The desktop guide explicitly introduced main chats (`DESIGN.md:401`) and Electron identifies then includes them (`ChatDirectory.tsx:283–300`). This is a desktop parity regression, not evidence that native v1 included them.
- `BotChats.tsx:165–174` also excludes main sessions from **Chats under Bots**. Main chats belong to the Bot row, not that child list.
- Owner-supplied issue/PR numbers are mismatched in this repository: #1153 is the Add-sheet video issue; #1190 is its closed video PR; #1194 is the closed clarify-context PR. They do not establish Sessions behavior. `fix/all-gateways-sessions` is PR #1295 and concerns merging gateway-owned native Sessions, not changing main-chat visibility.
In the Sessions directory, exclude Hermes main Bot Chats, including live, saved, searched and project rows, as on iPhone and iPad. Open a main chat from its Bot row or the existing chat drawer. Keep OpenClaw primary sessions listed. Neither platform’s Show menu offers a main-Bot-chat toggle (`HermesKit/Model/SessionFilterWords.swift:610–624`).

## Applied iPhone/iPad source

Both Mac companion and iOS `workspace.assemble` succeeded without compilation or simulators. The applied iOS source retains `SessionRules.isBotChat` and the recent/messaging/archive exclusions above. `v2/scripts/workspace.py:13,65,73` pins the native revision and installs the phone Sessions overlays. Native approval requests expire only against a gateway deadline (`HermesKit/Chat/ServerRequests.swift:2119–2140` in the assembled iOS tree); answering a clarify checks its prompt deadline (`:1817–1818`). Native runtime UI was not launched. No native overlay changes are needed for the desktop-only list regression.

## Screenshot provenance

All captures use the repository's fictional gateway, never a live account. `expired-clarify-before.png` and `expired-approval-before.png` are on base `ac3f02c3f`: the card says the request expired while Sample report remains in Needs you. `main-chats-before.png` is the first fix commit, before the visibility change: a live main-chat question is listed alongside side chats. `main-chats.png` and `side-chats-*` show the parity fix. `expired-{clarify,approval}-{1440,520}-{light,dark}.png` show the combined fixes; compact captures explicitly open the directory drawer. `expired-request.png` is intermediate evidence for the first commit alone (before the visibility fix). Captures were inspected in both appearances; no unrelated screenshot references were replaced.
