# Bots list view menu

Fictional Electron fixture captures from `tests/bots-view-workspace.spec.ts`, using the existing isolated HQ fixture. No live gateway, user conversation or personal account was used.

- `before.png`: unchanged `ac3f02c3f` during the RED test run; there is no visible funnel in Bots.
- `menu-light.png`: desktop 1440 × 900, light, reduced motion; the shared list-filter button opens the existing menu pattern. Sort/Group were previously available only from blank-space or creation right-click menus.
- `sort-light.png`: desktop light submenu with Recent activity selected and Manual available, over the flat list.
- `compact-dark.png`: desktop minimum 520 × 500, dark, increased contrast, reduced motion; Activity → Active now is selected, the filtered list is empty, and Clear remains visible. This is a compact Electron window, **not an iPhone screenshot**.

The captures were opened and visually inspected. Header controls and menu labels fit without clipping. Keyboard tests cover Enter, Right Arrow, Escape, trigger focus, selection, restart and return to the unsent draft.

## Native comparison and scope

The pinned native `96104daf` provides Sort By → Recent Activity / Manual and Group By → Sections / None. It does not offer name sorting. Show → All / Bots / Group Chats and Activity → Any Time / Active Now / Recently Active / Older are temporary filters. Recently Active means a message within seven days; a newly created but never-used Bot is Older. Creation time is nevertheless a recency ordering fallback, as in #1259.

Electron now exposes those choices from the visible funnel. It retains Bots in sidebar (All / Pinned only / None), Chats under Bots and Show hidden Bots from its existing menu. Faces/Rows for Pinned Bots is already at Settings → Appearance → Sidebar → Pinned Bots (Sidebar is a section heading) and is not duplicated here.

Sort, grouping and placement use the existing device-local `botSort`, `flatBots`, `rowOrder`, `sections`, `botVisibility` and related preferences. `src/sync.ts` and `src/shared/sync.ts` do not export Bot sort/group view settings; the native equivalents are also local. No new sync key or protocol was added. Session sort/group sync remains separate. A pre-existing saved drag order stays manual; without one, recency is the native-compatible default. Selecting Manual initially freezes the current order; switching to recency and back retains that saved order. Sort/group changes do not edit section assignments or section order. Explicit section moves under an active filter reorder only the visible section slots; hidden or empty user sections keep their saved positions.

The list remains scoped to the current gateway. Linked Bots keep their existing source sections and order; an active filter states that scope explicitly. This does not implement All Gateways. Grouping remains a separate menu choice with the current Sections/None preference adapter, so a future Gateway option can be added without coupling it to sorting or filtering.

Desktop-only parity restoration: iPhone/iPad already have these native menu choices. Mac and iPhone workspace assembly was checked; no native overlay was modified and no simulator was started. Native assembly is not native compilation or a runtime walkthrough.
