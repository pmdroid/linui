# PAS-3118 live-window input verification

The affected Mac's previous debug export reports macOS 26.6.2 (25G83). That export predates the routing change. No macOS version has been tested with the new routes in this workspace.

On the affected Mac, record `sw_vers`, the LinUI build, each target app's version, and the display layout and backing scales. Enable **Show input diagnostics** under Settings › Experimental › Live windows. Use **Copy input diagnostics** after each run. In a separate log, record each `NSWorkspace.didActivateApplicationNotification` and LinUI's key-window changes during the run. The trace's before and after snapshots can miss momentary activation changes.

| Route | Exercise | Expected evidence |
| --- | --- | --- |
| Auto, focus switch off | Click a link and a button in both Chrome and Grok Bot. Scroll with a trackpad and wheel. Type immediately after a click. Press Escape, then type again. | Clicks, scrolling and typing reach the picture's source. Escape ends interaction. LinUI retains its key window and stays frontmost. The system cursor stays at the same point during a stationary click or scroll. |
| Auto across displays | Repeat on 1× and 2× displays, with the source on the secondary display and covered by LinUI. Move the source between runs. | Events reach the intended control and scroll area. Trace points follow the source window in screen points. |
| Forced routes | Force `skylight` in Chromium and `pid` in an AppKit app. Force `pid` in Chromium, then `scroll:keys` for small trackpad deltas and wheel lines. | Trace shows the selected route. Chromium PID reports `chromium-pointer-unsupported`. Scroll keys accumulate small trackpad deltas and scroll in the expected direction. A missing SkyLight symbol reports `private-api-unavailable`. |
| Forced HID | Force `hid` with Allow brief focus switch off, then enable it and click once on an unobstructed target. | The disabled run reports `focus-switch-disabled`. With it enabled, measure the target's activation and LinUI's return, with a 250 ms target. Compare the real cursor before and after, and check that normal mouse movement resumes. |

Set the forced route with `defaults write com.pmdroid.linui experimental.liveWindows.inputTier -string skylight`. Delete the key and relaunch LinUI to return to automatic routing. The trace's `ok` means an event was submitted. Confirm delivery in the target UI.

SkyLight is resolved at runtime. Chromium's synthetic right-click behavior varies by target. Verify it separately if needed. The HID path uses a timed cursor restore after submitting the click pair. The measured outcome on the affected Mac is still pending.
