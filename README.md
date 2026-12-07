# ScreenControl

A native macOS app for saved display arrangements, workspace window layouts, and independent keyboard / Stream Deck actions.

## Features

- **Displays:** capture connected monitors, drag colored screen rectangles to arrange them, choose a primary display, and save multiple setups. No virtual desk.
- **Workspaces:** capture ordinary app windows, select which belong to a workspace, and restore their positions and sizes across displays.
- **Chrome tabs and profiles:** capture every tab in each normal Chrome window, including tab order and the active tab. Choose which tabs to include and which Chrome profile to use when reopening. Open Workspace adds missing tabs or recreates the saved browser window; Arrange only positions existing windows.
- **Sidecar actions:** separate Connect Sidecar and Disconnect Sidecar actions for a named iPad. Optionally apply a saved display setup only after the iPad connection state is confirmed. Repeating an action keeps its requested state.
- **Keep Awake:** temporary native power assertions, with Mac-only or display/screensaver-prevention mode, optional duration, and explicit On, Off, or Toggle actions. The menu-bar icon becomes a cup while active.
- **Actions:** create separately named actions for a display setup, arranging existing windows, or opening and arranging a workspace. Each can have its own global keyboard shortcut.
- **Repeat press:** choose Reapply, Show/Minimize, Open/Close Windows, or Open/Quit Apps for each workspace action. Reapply is the default. Quit Apps requires an explicit acknowledgement because unrelated windows in those apps can close too.
- **Menu bar:** apply a saved display setup, open a workspace, arrange existing workspace windows, or run a custom action directly. Direct presets always reapply; custom actions retain their configured repeat behavior.
- **Stream Deck:** companion plugin with separate Display Setup and Workspace actions. Choose saved presets directly or select a custom action for other repeat behavior. Works with keys on Stream Deck and Stream Deck +.
- **Apple Shortcuts:** copy an action's `screencontrol://run/<action-id>` link and use **Open URLs** in the Shortcuts app. Native App Intents discovery is not included yet.
- **Undo Window Arrangement:** restores positions of affected existing windows. It does not reopen closed documents or undo app termination.

The first press of a workspace action applies the layout. Closing or quitting on a later press requires both a previous successful application in this app session and matching live workspace windows. Manually closed windows cause the next press to take the apply/open path. Ambiguous window titles are skipped rather than selecting an arbitrary window, and close/quit uses stricter matching than ordinary arrangement. ScreenControl never force-quits apps or dismisses save prompts.

## Install and use

1. Download the latest successful **ScreenControl-macOS** artifact from [GitHub Actions](https://github.com/matgdp/screencontrol/actions/workflows/build.yml).
2. Extract `ScreenControl-universal.zip` and move **ScreenControl.app** to Applications. The workflow builds for both Apple silicon and Intel.
3. Open the app. This prototype is ad-hoc signed, not Developer ID signed or notarized; macOS may require approval in **System Settings → Privacy & Security**.
4. For workspace control, allow ScreenControl in **Privacy & Security → Accessibility**. Monitor arrangement does not require that permission. No Screen Recording permission is requested.
5. In **Displays**, capture and save each monitor setup. Applying a setup starts a **15-second trial**: choose **Keep** in the window or menu bar, or the app restores the old positions.
6. Arrange your app windows, choose **Workspaces → Capture Workspace → All App Windows + Chrome Tabs**, select the windows/tabs you want, and save. **Chrome Windows & Tabs Only** can capture Chrome without requiring Accessibility access. Chrome tab access requires its own Automation permission.
7. In **Actions**, create named actions and optional keyboard shortcuts. Shortcuts must include Command or Control; conflicts are reported. ScreenControl must remain running for global hotkeys. Action links can launch the app.
8. Double-click the `.streamDeckPlugin` installer. In Stream Deck, find **ScreenControl**, drag **Display Setup**, **Workspace**, **Sidecar**, or **Keep Awake** onto a key, and choose a saved display setup, workspace, or custom action. Workspace keys can open and arrange or arrange existing windows only. Click **Refresh Actions** after adding or renaming setups. Existing saved-action buttons remain compatible. Button titles and icons can be customized in Stream Deck.

The plugin shows a check when the app acknowledges an action and a warning for failures, partial window arrangements, or a missing acknowledgement. For display actions, the check means the trial started; you still need to choose Keep. App launch delivery alone is not reported as success.

## Chrome capture and restoration

- Capture reads the full ordered `tabs` collection for **every normal Chrome window**, across open profiles; it does not switch through active tabs. Expand a Chrome window in the editor to inspect and select individual tab titles and URLs. Incognito windows are excluded.
- Allow ScreenControl to control Google Chrome when macOS asks, or in **Privacy & Security → Automation**. This is separate from Accessibility. No extension, remote-debugging port, or Chrome **Allow JavaScript from Apple Events** setting is needed.
- The **Reopen with profile** selector uses Chrome's local profile names and directory identifiers. If the profile can be identified from the window title, it is preselected; ambiguous profiles require your selection. ScreenControl does not guess a profile based on website titles or use the default profile silently.
- Existing windows are identified by their Chrome window ID and browser process session, so switching the active tab does not lose the window. After a browser restart, a window is reused only when its profile and saved tabs identify it unambiguously. Otherwise the action reports the ambiguity instead of moving or closing an arbitrary window.
- **Open and arrange workspace** restores only missing saved URLs, retaining extra tabs you opened yourself. Intentional duplicate URLs retain their saved count. It restores the saved active tab; it does not close/reorder unrelated existing tabs. A newly recreated window receives the saved tab order.
- Chrome profiles are opened using the selected installed profile. Capture is a URL list, not a full browser session backup: tab history, forms, tab groups, pinned state, and authenticated page state are not serialized. URLs requiring sign-in still use the selected profile's existing cookies.
- Temporary URLs such as `blob:`, `data:`, and `javascript:` are shown in the capture but are not executed on restore; the action reports them. Missing tabs in an Arrange-only action are not reopened.
- Workspaces captured before 0.2.0 have only window geometry. **Recapture** them to add all-tab data. The saved display setups remain compatible. Configurations containing browser tab data use schema 2 to prevent older apps silently overwriting it; install the current Stream Deck plugin as well.

## Keep Awake (caffeinate)

Choose **menu bar → Keep Awake**, or use **Settings → Keep Awake**. Select Mac-only mode or **Keep display awake / prevent automatic screensaver**, choose 15 minutes through 8 hours or **Until stopped**, and start the session. Changes to menu/settings options apply when you click Start or Apply Options / Restart Timer. Stop is available while other layout actions or display trials are running.

Create named **Turn Keep Awake on**, **Turn Keep Awake off**, or **Toggle Keep Awake** actions for hotkeys and the new Stream Deck **Keep Awake** action. On restarts the session and timer; Off stops ScreenControl’s current session; Toggle reverses its state. Install plugin **0.4.0** with this app so configuration schema 4 and all older actions are recognized.

There is one active session per ScreenControl process. Sessions start off after app launch, expire automatically if timed, and end on Quit. Closing the editor leaves the app and session running. Changing modes replaces the old assertion rather than accumulating them. This uses the native IOKit power assertions behind caffeinate: PreventUserIdleSystemSleep in Mac-only mode, or PreventUserIdleDisplaySleep in display mode (also used by [SDL’s macOS implementation](https://github.com/libsdl-org/SDL/blob/main/src/video/cocoa/SDL_cocoaevents.m) to suspend the automatic screensaver). No global screensaver, password, lock-screen, or sleep preference is rewritten, and no synthetic keys or mouse movement is used.

Power assertions are requests to macOS, not a way to override explicit Lock, Sleep, lid closure, or system power policies. Display mode prevents idle display sleep and requests automatic screensaver prevention; it does not stop a manually started screensaver or unlock a locked session. Other apps may still hold their own assertions after ScreenControl stops. This feature requires no Accessibility or Screen Recording access.

Automated checks cover session modes, replacement, expiry, stale timers, failures, and action compatibility. CI also creates and releases native assertions and checks their properties. Long idle screensaver behavior on the user’s Mac remains an acceptance check.

## Sidecar setup

1. In **Actions → New Action**, choose **Connect Sidecar** or **Disconnect Sidecar**.
2. Enter the exact iPad name shown by macOS, or click **Find iPads** and choose it. Discovery opens Displays and reads available names; it does not connect anything. An iPad whose name does not contain “iPad” can be entered manually.
3. Optionally choose **Then apply display setup**. Use a setup captured with the iPad for Connect and one captured without it for Disconnect.
4. Save the action, optionally assign a hotkey, and select it in the **Sidecar** Stream Deck action or the menu bar’s **Sidecar** submenu. Install plugin **0.3.0** alongside this app; it also retains previous buttons.

The app requires Accessibility permission and the normal Apple Sidecar prerequisites. It matches the entire device name and refuses ambiguous matches. A state-changing operation must show both the device control changing and exactly one corresponding display appearing/disappearing, stable across three checks. Other simultaneous monitor changes cause an error and skip the saved layout. Missing/unavailable controls and connection timeouts are reported; the app never replays recorded screen coordinates. If macOS acknowledges iPad selection without changing the selected display, it can click the named iPad control at its current Accessibility bounds, only after verifying focus and hit-testing that the point belongs to that same control. It confirms selection before locating Disconnect. Already connected/disconnected devices take the corresponding no-op path.

A linked layout retains the 15-second Keep/Revert trial. Revert restores positions **after** the Sidecar change; it does not undo connection/disconnection. If Sidecar succeeds but a layout is incompatible, the connection remains in the requested state and the app reports the layout error. Sidecar actions use configuration schema 3 so older apps cannot silently discard them. Existing schema 1/2 configurations still load.

If a Sidecar action stops, use **menu bar → Sidecar → Copy Last Diagnostics** or the button in Settings. The local `sidecar-last-attempt.json` report contains the app/macOS version, Accessibility status, last step, and error. It does not capture screenshots or screen recordings. The app explicitly selects Displays in the Settings sidebar if the pane deep link does not navigate there, and reads the display selector separately from unrelated Settings content.

Native Connect and Disconnect actions, linked layout Keep trials, and the regression case starting with the HP monitor selected were validated on the development Mac in 0.3.2. Automated checks do not connect to an iPad.

## Scope and current limits

### Accessibility is enabled, but workspace capture says it is not

macOS authorizes a specific app's code identity, not just its display name. This prototype uses ad-hoc signatures tied to the compiled code, so replacing a build can leave an enabled entry for the previous build. A second copy with the same name can also be confusing.

1. Install the downloaded **ScreenControl.app** in Applications and quit older copies, including any development copy launched from the checkout.
2. Open that installed app and choose **Workspaces → Already Enabled?** to see its exact running path.
3. In **System Settings → Privacy & Security → Accessibility**, select the old ScreenControl row and remove it with the minus button. Add the installed app using plus, then enable it. Your saved layouts are not affected.
4. ScreenControl checks the live macOS permission status every second, including while System Settings or a sheet is open. If macOS requires a restart, quit and reopen the same installed copy.

Use **Show This App in Finder** to locate the exact copy, or **Copy Diagnostics** if access still does not work. Diagnostics include process identity, app path, code requirement, and trust status, but no window titles or layout contents. The app cannot grant itself access, and does not reset permissions or alter the TCC database.

### Other limits

- macOS **14 Sonoma or later**. The plugin requires **Stream Deck 7.1 or later** and uses its bundled Node.js 24 runtime; users do not need Node installed.
- Display profiles change **positions and primary display**, retaining current resolution, scaling, refresh rate, orientation, and mirroring. The connected display identities and sizes must match the saved setup. Recapture after resolution / orientation changes. Arrangements last for the current login session and can be reapplied later.
- Use **Connect Sidecar** before applying an iPad display setup, or connect it manually. Sidecar actions automate the named controls in System Settings → Displays using Accessibility. The window opens during the action; no screen recording, general mouse recorder, private Sidecar API, or extra Chrome Automation grant is used. The controls currently target the English macOS UI observed on Tahoe. macOS UI changes can require an update.
- Recognized-monitor automatic switching and workspace variants per monitor combination are future work. This version uses explicit actions.
- Ordinary windows only. Full-screen windows, Spaces creation / movement, and app-specific floating panels are excluded. Accessibility support and minimum window sizes vary by app.
- Open Workspace launches saved apps and restores Chrome tabs/profiles as described above. Other apps' documents are not reopened. Multiple indistinguishable windows may be skipped. Missing apps/windows and unsupported changes are reported in the status line.
- Window positions use proportions of the usable display area. A per-action option moves windows to the primary display if their saved screen is missing; disabling it leaves those windows alone.
- Close/quit behavior checks live windows, and reapplying after an app restart starts with arrangement again. Window minimize state and closed documents are not part of arrangement undo.
- Keep/Revert is app-managed. Normal Quit reverts a pending trial; an app crash or force-quit during the trial can leave the trial arrangement in place. Use System Settings → Displays if recovery is needed.
- Stream Deck button operation on physical hardware and actual display reconfiguration still need an on-device acceptance test. No automatic monitor or app rearrangement happens just by launching ScreenControl. Keep Awake also starts off.

## Menu-bar mode

ScreenControl runs in the menu bar by default, without a Dock or Command-Tab entry. Choose **Open ScreenControl** from its menu-bar icon to edit layouts; closing the editor keeps Stream Deck and keyboard shortcuts running. Enable **Show in Dock** in the menu bar or **Settings → Appearance** for a regular Dock icon. This preference applies immediately and is remembered on this Mac. **Quit ScreenControl** in the menu bar stops the app.

## Action links

Stream Deck and action links run in the background, including when the editor is closed or the app needs to start. Open ScreenControl from the Dock or menu bar to edit layouts. Display trials still require Keep from the menu bar within 15 seconds; otherwise they revert. The menu bar shows the most recent status or error.

The menu bar and Stream Deck use the same execution path as keyboard shortcuts. Direct links also work from Apple Shortcuts or other launchers:

- `screencontrol://display/<display-setup-id>` — start the display trial.
- `screencontrol://workspace/<workspace-id>` — open missing apps/tabs and arrange.
- `screencontrol://arrange/<workspace-id>` — arrange existing windows only.
- `screencontrol://run/<action-id>` — use a custom action and its repeat behavior.

IDs are UUIDs from the saved configuration. Direct preset links always reapply and never toggle close, minimize, or quit.

## Data and privacy

All app data stays on the Mac at `~/Library/Application Support/ScreenControl/configuration.json`. It contains display identifiers, app bundle identifiers, Sidecar device names and learned display identifiers, window titles, optional document identifiers, geometry, Chrome tab titles/URLs and profile selection, and action settings. The plugin reads this file locally and opens only UUID-based ScreenControl action links. Per-request acknowledgement files are local and expire after a day. There is no telemetry or cloud account. Browser capture sends no data to an external service; restoring a URL naturally loads that website in Chrome.

Do not commit your configuration file: window titles and document identifiers can contain private information. An unreadable or newer configuration is preserved and saving is disabled rather than silently overwriting it.

## Development

SwiftPM, SwiftUI, AppKit, Core Graphics, Accessibility, and Carbon global hotkeys; no third-party Swift dependencies. Sources are split into App, Models, Stores, Services, Views, and Support. The Stream Deck bridge uses Node built-ins and the Stream Deck WebSocket protocol, with no runtime npm dependencies.

```sh
./script/build_and_run.sh             # build a real .app bundle and launch
./script/build_and_run.sh --verify    # launch and verify the process
./script/build_and_run.sh --build-only
./script/build_and_run.sh --debug     # launch in LLDB
./script/build_and_run.sh --logs
./script/build_and_run.sh --telemetry
./script/test.sh                      # XCTest + Node tests; full Xcode required
./script/smoke_test.sh                # same core behavior checks with Command Line Tools
./script/package_app.sh release universal
./script/package_plugin.sh            # requires Node 24 + npm/npx
```

The Codex Run action invokes `script/build_and_run.sh`. Debug builds now produce **ScreenControlDev.app**, with a separate bundle identifier, `screencontrol-dev` link scheme, and `ScreenControl Dev` support directory. They do not overwrite the installed app or share its Accessibility permission entry, saved layouts, or production Stream Deck actions. Release builds keep the original ScreenControl identity and data directory. This separation prevents local rebuilds from invalidating permissions for the copy used day to day.

Build scripts keep compiler caches inside the checkout and disable SwiftPM's nested build-tool sandbox to work in managed development environments; this does not change macOS security settings. Builds are staged in ignored `dist/`. Set `SCREENCONTROL_OUTPUT_DIR` to package into a separate output directory when preserving an existing local app.

GitHub Actions runs XCTest and Node tests, builds the universal app, verifies both architectures and the ad-hoc signature, validates and packages the plugin with Elgato's official CLI, and uploads the app ZIP and plugin installer. Builds are not automatically published as releases.

## Acceptance checks

- Start Keep Awake with and without display mode; check idle behavior, timed expiry, Stop, app quit, and manual Lock.

- Save two connected-display setups; apply each, exercise Keep and the timed Revert, and verify the primary screen.
- Save a workspace containing two different windows from one app; test exact matching and report skipped ambiguous windows.
- Exercise every repeat option; manually close one saved window between presses and verify it takes the restore path.
- Check unsaved-document prompts remain visible for Close and Quit. Check unrelated app windows are untouched by Arrange and Close.
- Disconnect a saved monitor and test the primary-display fallback option. Reconnect Sidecar before testing iPad layouts.
- Install the plugin, assign distinct actions to separate keys, and verify acknowledgements and missing-action warnings on actual hardware.
