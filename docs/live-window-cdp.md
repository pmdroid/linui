# Exact browser input in Live windows

In **Settings › Experimental › Live windows**, turn on **Exact browser input (CDP)** and select **In the background**. The CDP setting is off by default. Allow Screen Recording for the capture and Accessibility for viewport detection and keyboard forwarding.

## Chrome

Open a link from LinUI with **Open links in embedded Chrome** enabled. LinkOpener launches Chrome with a dedicated data directory at `~/Library/Application Support/LinUI/Live Chrome` and a local DevTools listener at `127.0.0.1:9222`. Each link opens a new window in that profile so the tile can follow it. The profile persists between launches and has its own cookies and sign-ins. Chrome 136 and newer require a separate data directory for remote debugging. [Chrome remote debugging changes](https://developer.chrome.com/blog/remote-debugging-port)

To start the same profile manually, run:

```sh
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --user-data-dir="$HOME/Library/Application Support/LinUI/Live Chrome" \
  --remote-debugging-address=127.0.0.1 --remote-debugging-port=9222 --new-window
```

With the toggle off, LinUI opens subsequent links through the normal Chrome launch path. Quit the dedicated Chrome instance to close its debugging listener.

## Electron and Grok Bot

Quit the app fully, then run its executable with the Chromium debugging flags. Use the actual bundle and executable names for your installation.

```sh
"/Applications/Grok Bot.app/Contents/MacOS/Grok Bot" \
  --remote-debugging-address=127.0.0.1 --remote-debugging-port=9223
```

The app must support these Chromium flags. If you maintain the Electron app, you can configure the port with `app.commandLine.appendSwitch('remote-debugging-port', '9223')` before the `ready` event. Use one window and one visible page when the app lacks CDP window bounds. Quit the debug-enabled instance when done. A DevTools port gives other local processes access to the browser or app, so keep it on loopback. [Electron command-line switches](https://www.electronjs.org/docs/latest/api/command-line-switches)

## Routing and limitations

LinUI checks that the DevTools browser PID owns the captured window. In Chrome it matches the native window bounds to CDP bounds and requires a single visible page in that window. In Electron, if the bounds command is unavailable, LinUI requires a single native window and a single page in the process. It maps the native Accessibility web area's screen points to viewport CSS pixels. Browser chrome, ambiguous windows or pages, and unsupported viewport layouts are skipped. The CDP route uses no HID fallback if a connection or mapping fails.

Chromium can interpret a synthetic right-click on web content as a left-click outside CDP. Some canvas and game apps ignore per-process pointer events altogether. A successful OS post only confirms submission. Select **Show input diagnostics** and use **Copy input diagnostics** to see which route ran and why a pointer event was dropped. To isolate CDP, set `defaults write com.pmdroid.linui experimental.liveWindows.inputTier -string cdp`. Delete that key to restore automatic routing.

## macOS acceptance recheck

Run this matrix on a Mac with Chrome 136 or newer and the Grok Bot build you use. This checkout was verified on Linux. The runtime checks below remain open.

| Check | Expected result |
| --- | --- |
| Chrome and Grok Bot with CDP enabled | Left click, double-click, right-click, drag, trackpad scrolling, and wheel scrolling affect the captured page. |
| Two Chrome windows, multiple tabs, and a second Chrome profile | Only the visible tab of the captured window receives input. Ambiguous bounds and the wrong process produce a CDP diagnostic without a pointer post. |
| Cursor and focus | With CDP selected, the real cursor stays in place. LinUI remains frontmost and key throughout, with no source-app activation notification. Repeat while another window covers the source. |
| Keyboard and Esc | Typing immediately after a click reaches the source. Esc releases interaction. |
| Coordinate mapping | Repeat at 1× and 2×, with browser zoom, and on a secondary display. Browser toolbar clicks are skipped and the diagnostics show the reason. |
| CDP off | Recheck the existing Chrome and Grok Bot pointer and keyboard behavior. The default route in the PAS-3110 baseline still uses HID for pointer input. Its cursor and focus behavior must be checked separately. |
| Foreground delivery | Select **Raise the window briefly** and confirm the source receives the click, LinUI returns within 250 ms, and the cursor returns to its starting point. |
