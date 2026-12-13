# Mac Tasks A2 navigation (#1083, stage 1)

The main Catalyst window keeps its app sidebar unchanged and puts the Tasks lists sidebar beside the selected view at all times. No panel means the existing wide table; a task or bot chat means the existing compact task rows plus a right panel. The window does not collapse either sidebar to open a panel. The internal lists sidebar remains resizable but cannot be hidden in this layout.

## Routing and restoration

- Tasks retains its controller, view, query, bot scope, priority/tag filters and task ordering. Opening a task bookmarks the wide list's content offset **before** revealing the selected row. Opening a workspace bot tab uses the tab controller's chat factory directly, without navigating through Sessions or selecting a Tasks list.
- Selecting another task replaces the detail stack, preserving the original wide-list bookmark. Both the panel X and Escape close through `RootSplitController.closeDetail`; its empty-detail notification restores the wide renderer and then applies the bookmark after the collection snapshot has settled.
- Escape keeps the normal cancellation ladder for sheets, alerts, Find, dictation, questions and an actively edited chat composer. With list/panel focus and no such transient control, it closes the panel without clearing Tasks search.
- Choosing a different view/list discards the old view's scroll bookmark. Keep an open task only if its ID is still among the new view's filtered task groups (computed before the asynchronous collection snapshot settles); otherwise close it. Bot chats stay open across view/list changes. This is intentionally a navigation policy, not an automatic close whenever a background task refresh changes membership: a background status or assignment update must not dismiss its editor.
- Panel width is adaptive (normally 390–560 pt at 100% UI scale), reserving a 220 pt lists sidebar and a 280 pt compact list where the available width requires that tradeoff. App sidebar state is not written by Tasks routing. The inspector continues to use the existing inspector fit rules; it cannot fold the Tasks lists away to make room.

## Other platforms and windows

All new routing/renderer decisions are `targetEnvironment(macCatalyst)`-guarded. The iPhone grouped overview, modal task presentation and iPad routing are unchanged. `TasksNavigationLayout`'s old threshold rules remain in use outside the main Mac window.

The separate Mac Tasks window retains `TasksWindowController` and `TasksWindowLayout`, including its own selection and close callbacks. Its existing narrow-window behavior can show detail full-width; A2 is not forced into that window.

## Verification seams

`MacTasksPanelState` contains the panel/bookmark transitions and width policy, with unit tests. `-HQDemoLists -HQDemoTasksPanel YES` enables offline in-process demo data and pointer-free action replay in DEBUG Catalyst only. It never switches layout behavior: all screenshots exercise production routing. `-TasksPanelState`, `-TasksPanelWidth`, `-TasksPanelWork` and `-TasksPanelStress` choose actions/data for captures and emit a JSON state receipt. Captures must use an isolated bundle/keychain service and PID-qualified window IDs, then terminate only that demo PID. No release switch or prototype variant is included.
