# All Gateways Sessions and bot-picker audit

## Status: partial implementation, NOT verified or ready to ship

Branch: `fix/all-gateways-sessions`, base `feat/all-gateways-phase1` (`801b68ba`).
Model: `gpt-6.1-sol`.

The owner's expanded requirement (every bot picker/filter must offer all signed-in gateways, owner-qualified and gateway-labelled) is stronger than the phase-1 design. The existing spec explicitly says its decisions were proposed, not signed off (`docs/spec/3x-all-gateways.md:4`). The expanded requirement supersedes that limitation for pickers; this patch DOES NOT yet implement every picker.

## Build provenance and cause

- `build/nightly-last-upload.txt` identifies build `202612161113`; `build/nightly-report.txt` starts at 11:13:45 and includes phase1 `801b68ba` using a recorded resolution, chats-under `0b958a78`, push-every-gateway `3621e811`, pinned-cross-gateway `d0fd46e9`, same-profile-followups `d75fe6e8`, reconnect `d09bb79a`. Its composed `roubox/nightly` tip is `625629341a190d68be6c11b52ed63f1e55c65043`, timestamp 11:13:50.
- `AllGatewaysMode` persists a device-local Boolean under `hqn.allGateways` and posts `hqn.allGateways.didChange`: `App/Settings/AppPreferences.swift:468-510`.
- AppModel observes it to reconcile secondary connections, not to combine Sessions: `App/AppModel.swift:235-253`. `isAllGatewaysActive` uses saved accounts and the focused account: `App/Gateways/AppModel+AllGateways.swift:6-10`.
- The focused account still owns `AppModel.sessionStore`; `AppModel.sessions` is exactly `sessionStore?.sessions ?? []`: `App/AppModel.swift:341`. Sessions reads that single store at `App/Sessions/SessionsViewController.swift:324`, and its list rebuild uses its live rows, or `services.sessions`: same file `2089-2102` on the base.
- Checked the actual composed nightly, phase1, chats-under, both 1263 branches, push-every-gateway, reconnect and phase2-scaffold: ALL have this same single-store Sessions input. Initial All Gateways commit `3cc13593` did too (`SessionsViewController.swift:283,1966` at that commit). No evidence that merged Sessions was removed by rerere.
- Historical misleading UI did exist: `3cc13593` added the global mode to the title switcher; `791dee1a` added selectors; `c28e739a` deliberately restored the global switcher on non-section pages and changed Sessions' subtitle to the actual focused gateway. Phase1 never added merged Sessions.
- The specification explicitly defers Sessions sections to phase2: `docs/spec/3x-all-gateways.md:31,53-54,128,163-180`. D11's flat merged list is also phase2 (`:108-121`).
- Chats-under adds secondary `SessionStore`s to `MultiGatewayPool`, but no merged Sessions controller/model. Full Sessions merging is not just the Bots roster: needs account-qualified session row IDs, owner-qualified projects, search, archive/delete/read/manual-order actions and chat opens, loading/offline states, plus shared per-page view settings. Reuse those pool stores rather than duplicating their lifecycles.

## Top-level page and gateway picker inventory

Evidence references the branch base where indicated; new helper/selection code is in the candidate.

| Page / surface | Follows All Gateways? | Intended in existing spec / expanded requirement | Evidence |
|---|---|---|---|
| Bots | Yes: gateway sections; its selector filters only Bots | Phase1 yes (D3/D10) | `App/Bots/BotsViewController.swift:370`; `App/Gateways/AppModel+AllGateways.swift:14-115`; spec `:127` |
| Sessions | No merged data. Candidate explicitly says `Gateway A only` and explains the limitation under global All Gateways | Sections/merged list phase2; honest actual scope now | `App/AppModel.swift:341`; `App/Sessions/SessionsViewController.swift:324,358`; spec `:53-54,128` |
| Tasks | One focused gateway, page rebuilt on focus; no page-level selector in phase1 | Sections phase2; all-owner bot filters required now | `App/Pages/PagesTabs.swift:203-218,537,737-745`; spec `:130` |
| Tiles / Artifacts | One focused gateway; not merged | Sections phase2; all-owner bot filters required now | `App/Pages/PagesTabs.swift:124-127,601-608`; spec `:131` |
| Jobs | One gateway; global gateway switcher | Single gateway, independent pages-gateway deferred | `App/Pages/PagesTabs.swift:228-253`; spec `:132` |
| More | One gateway's tools and configuration; gateway switcher global | Single gateway | `App/Pages/PagesTabs.swift:235-260`; spec `:132` |
| Settings / Gateway | Global toggle accurately controls mode; gateway-specific settings remain focused | Single gateway; device settings global | `App/Settings/GatewayPageView.swift:174-187,505-512`; `App/Pages/PagesTabs.swift:768-784`; spec `:135` |
| Files / Terminal / Changes | One gateway; page-tab selectors hidden in phase1 | Single gateway | `App/Pages/PagesTabs.swift:537,737-745`; spec `:133,139-140` |
| Kanban / Star Map / Spawn Tree | One gateway | Single gateway | same page-tab attachment; spec `:134` |
| Messaging / Marketplace / Capabilities / Connectors / plugin pages | One gateway | Single gateway pages, but all-owner bot pickers required by added scope | same page-tab attachment; spec `:136` |
| Import Sessions | One gateway's importer | Single gateway; owner-qualified destination picker now required | spec `:137`; `App/Pages/More/ImportSessions/ImportSessionsPage.swift:133` |
| Search / Open Quickly bots | Yes, uses unified roster for nonempty search | Cross-owner bot search already implemented | `App/Pages/More/MoreSearchUI.swift:313-342` |
| Search / Open Quickly sessions and recent chats | No; `context.services.sessions` is the focused gateway only | Not described as merged in phase1; added picker scope must not imply all-owner session search | `App/Pages/More/MoreSearchUI.swift:343-365` |
| Mac sidebar bots and foot | Yes: unified bot roster; foot is global mode switcher | Phase1 yes | `App/Mac/MacSidebar.swift:1448,2014`; spec `:30,142-156` |
| Mac sidebar Tools / Sessions | Tools rebuild for focus; Sessions single store. Candidate adds actual gateway line to Sessions on Mac too | D4 stable pages-gateway is explicitly deferred | `App/Root/MainTabController.swift:251-254`; spec `:174-180` |
| iPad layouts | Same Sessions/Bots/Pages controllers, not a second merged data model | Same scope semantics as iPhone; two panes only affect presentation | `App/Root/MainTabController.swift:193-247`; `Tests/IPad/PaneSameProfileGatewaysTests.swift:7` |

## Every bot-filter/picker family found

“Candidate” below means code written, NOT a passing verification result.

| Picker / filter | All-owner support and remaining work | Evidence |
|---|---|---|
| Sessions All Bots dropdown, Mac scope dropdown, Projects bot submenu | Candidate uses unified signed-in roster, gateway subtitles, `ScopedBotKey(accountId,profile)`, revalidates owner, focuses B before setting B's `SessionStore.botFilter`. No merged All Bots data. | `App/Gateways/GatewayBotPicker.swift`; `App/Sessions/SessionsHeaderView.swift:1709`; `App/Sessions/SessionsViewController.swift` `allGatewaysBotMenu`, `installHeader` |
| Sessions bot-chip rail / project-card quick bot choices | Still focused gateway; **not fixed**. Single-local-bot header visibility also needs coverage. | `App/Sessions/SessionsViewController.swift:3003-3006,3686`; `App/Sessions/SessionsHeaderView.swift:941`; `App/Sessions/ProjectCard.swift:1519` |
| Tasks filter menu / Jobs scope / Tiles scope | Candidate updates central `ScopeMenu` to all-owner choices; after focus writes the new owner's namespaced `PagesScope`, notifying new page instances instead of invoking old-client closures. | `App/Pages/Jobs/JobRowView.swift:347-381,415-461`; `App/Pages/PagesServices.swift:51-110`; `App/Pages/Tasks/TasksViewController.swift:1743`; `App/Pages/Artifacts/ArtifactsViewController.swift:198`; `App/Pages/Jobs/JobsViewController.swift:429` |
| Task New / helper assignment | Focused `model.bots`, **not fixed**. Existing task owner cannot be silently changed; need explicit scoped destination and keep writes on the task owner or explicit transfer semantics. | `App/Pages/Tasks/NewTodoSheet.swift:745` |
| Task list settings / per-bot suggestions / task settings | Focused bots, **not fixed** | `App/Pages/Tasks/TaskListViews.swift:367`; `App/Pages/Tasks/TodoSettingsSheet.swift:271,459,509` |
| Task plain-view bot filters | Focused `bots`, **not fixed** | `App/Pages/Tasks/TaskPlainView.swift:388,395` |
| Goal New / team / lead selectors | Focused `model.bots`, **not fixed**; persisted team members are profile strings tied to one goal owner | `App/Pages/Goals/NewGoalSheet.swift:312`; `App/Pages/Goals/GoalTeamSheet.swift:230`; `App/Pages/Goals/GoalSheets.swift:501` |
| New Tile bot chips | Focused `model.bots`, **not fixed**; choosing B must create on B, never mutate A's store | `App/Pages/Artifacts/NewTile.swift:190,197` |
| Shared bot pill rail | Focused bots, **not fixed** | `App/Pages/BotPillRail.swift:54` |
| New Chat go-to sheet / Choose a Bot / project picker | Focused bots, **not fixed**. Destination must focus its owner before loading that owner's projects and creating the chat. Must not reuse gateway A's folder/project key on B. | `App/Sessions/SessionsOrganizer.swift:557-575,580-630,781-819,1313,1415` |
| Phone bot-chats drawer scope | Focused bots, **not fixed**; drawer already pins its account and must be dismissed/recreated for owner switch | `App/Chat/PhoneBotChatsDrawer.swift:2041-2067` |
| Search bot results | Existing all-owner roster and account-qualified item IDs; already supported | `App/Pages/More/MoreSearchUI.swift:313-342` |
| Sessions search scope | Current store's bot/project filters only; **not fixed** beyond choosing B through Sessions dropdown first | `App/Sessions/SessionsViewController.swift:2867,3009,3160` on base |
| Favorites / Quick Actions setup bot choices | Profile-only choices, **not fixed**. Its persisted tile/action destination must acquire account identity before cross-owner writes. | `App/QuickActions/QuickActionSetup.swift:860,1150,1173,1212`; `App/QuickActions/FavoritesLiveModel.swift:14-26,1269` |
| Mac sidebar bots | Existing scoped unified roster, already supported; sidebar Tools still gateway-scoped | `App/Mac/MacSidebar.swift:1448-1475` |
| Settings config bot selector | Focused bots, **not fixed** | `App/Settings/Config/SettingsBotScope.swift:69` |
| Settings New Chat keyboard default / shortcut default | Focused bots, **not fixed**; existing account-scoped preference must preserve owner on selection/execution | `App/Settings/SettingsRootView.swift:169-204` |
| Proactivity bot pop-up | Focused profile choices, **not fixed** | `App/Settings/ProactivityBetaPage.swift:178,1412-1425` |
| Capabilities bot selector | Shared `MoreBotPicker` over focused roster, **not fixed** | `App/Capabilities/CapabilitiesViewController.swift:189` |
| Marketplace bot selectors | Focused model bots, **not fixed** | `App/Capabilities/Marketplace.swift:791,1653` |
| Files / Changes workspace bot selector | Shared `MoreBotPicker` over page-owned roster, **not fixed** | `App/Pages/More/Workspace/MoreWorkspacePages.swift:1095` |
| Star Map bot selector | Shared `MoreBotPicker` over page-owned roster, **not fixed** | `App/Pages/More/StarMap/StarMapPage.swift:64` |
| Import destination bot selector | Shared `MoreBotPicker` over importer owner, **not fixed** | `App/Pages/More/ImportSessions/ImportSessionsPage.swift:133` |
| Messaging bot selector | Shared `MoreBotPicker` over page owner, **not fixed** | `App/Pages/More/Messaging/MessagingPages.swift:169` |
| Shared More page bot row (Connectors and other callers) | Focused roster, **not fixed**; changing only the list is unsafe because its `Binding<String>` still targets A's model/client | `App/Pages/More/Kit/MorePageKit.swift:173,193-302,314-326` |
| Job editor bot / delivery selectors | Focused model/group bots, **not fixed** | `App/Pages/Jobs/JobEditorView.swift:182,621` |
| Connect Apps Choose Bots | Focused model bots, **not fixed** | `App/ConnectApps/ConnectAppsViews.swift:689` |
| Group New / Add or Remove Bots | Deliberately gateway-local, **not fixed**; groups currently persist local profile names and cannot drive remote seats. Owner requirement needs contract/design work, not a roster substitution. | `App/Groups/GroupBotsPicker.swift:85-101,306`; spec `docs/spec/3x-groups.md:56` |
| Plugin web-page Show For selector | Focused `otherBots`; **not fixed**; selecting another profile reconstructs only this gateway's plugin page | `App/Capabilities/PluginPages/PluginWebPage.swift:322-335` |
| GBrain Show For selector | Focused `bots`; **not fixed**; saves a gateway-local MoreBotChoice | `App/Capabilities/PluginPages/GBrainHome.swift:237-252` |
| Mac start-page bot selector | Focused `model.bots`; **not fixed** | `App/Root/MainTabController+LaunchChat.swift:338-363` |
| Project drawer Default Bot selector | Owner-bound project bot profiles; **not fixed**, cross-owner project identity requires an explicit destination | `App/Chat/DrawerActions.swift:110-118` |
| Mac workspace overflow Bots | This is an open-tab switcher rather than the full bot roster; tabs may be multi-owner, but labels look up the focused roster and lack gateway subtitles. **Not fixed** | `App/Mac/MacWorkspaceBar.swift:348-365` |
| OpenClaw Skill Workshop / usage agent picker | OpenClaw explicitly outside All Gateways' effective Hermes mode, not a Hermes merged picker | `App/OpenClaw/OpenClawSkillWorkshopView.swift:773`; `App/Pages/More/CommandCenter/OpenClawUsageEnhancements.swift:1160`; `App/Settings/AppPreferences.swift:484-502` |

## Verification receipt so far

Evidence directory (outside worktree): `build/evidence-ag-sessions`.

- Baseline build-for-testing completed after correcting one test-fixture compile error (`account.label` is nonoptional).
- Baseline RED `red.xcresult` / `red.log`: 3 tests, 2 failed, 1 passed, 7 issues. Six issues concern the missing explicit scope notice. One was a fixture assertion using an unqualified snapshot key; corrected to inspect `list.groups` session IDs, not yet rerun.
- Candidate build/test command did NOT run: wrapper refused below its 25 GB disk gate (15 GB free). Gate-waiting process was stopped, not bypassed. My derived data is about 5.3 GB; removing only my files cannot reach 25 GB. No other worktree or Time Machine snapshot was removed.
- `python3 .github/scripts/leak_check.py origin/main` and `git diff --check` passed before staging; final staged checks and merge-tree receipts should be read alongside this document.
- Required full Suites, candidate UI screenshot, merge checks and cleanup remain outstanding until explicit receipts exist. No screenshot has been fabricated; no simulator capture has yet been inspected.

## Next safe steps

1. Free enough space through owner-approved cleanup of other artifacts; never lower the gate or thin Time Machine snapshots without consent.
2. Compile candidate; run new `AllGatewaysSessionsScopeTests` and `AllGatewaysBotPickerTests`; fix any actual compile/test findings.
3. Finish the expanded picker scope (table above), including owner-qualified destination values, not just larger arrays. Add same-name owner-A/owner-B, sign-out/stale menu, failed-focus and one-gateway parity tests.
4. Exercise actual Sessions scope menu on `Q Sessions AG`, inspect screenshot, then run all Sessions/AllGateways/ChatsUnder/SameProfile suites. Merge chats-under in a disposable combination for its additional suites without duplicating SessionStore ownership.
5. Run Catalyst compile-only because Sessions' gateway line now exists on Mac; use the slot wrapper and English/US flags for every xcodebuild.
6. Re-run leak/diff and merge-tree against push-every-gateway and chats-under; retain only report/screenshots, clean own derived data and simulator, no push.
