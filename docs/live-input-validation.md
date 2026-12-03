# Live input validation

On a Mac, enable **Show input diagnostics** in **Settings › Experimental**, then open
**Help › Live Input Diagnostics**. Refresh the window list and grant Screen Recording
if prompted. Use **Accessibility…** to grant permission for the native tiers.

Run each applicable tier against the same target and setup before changing apps.
Reset the target between trials. Run once with the test point exposed and again
with an opaque window covering that point. Bring LinUI to the front for both.
The coverage check uses WindowServer bounds and stacking order, so use a solid
window and aim away from its rounded corners or shadows.

| App | Scratch setup |
| --- | --- |
| Finder | Use a temporary folder with enough disposable items to scroll. |
| Safari | Use a static test page with a button or link whose response is visible. |
| Chrome | Use the same page in a single-window test profile. Run CDP separately with exact browser input enabled and the existing local debugging setup. |
| TextEdit | Use an untitled document with multiple lines of sample text. |
| Terminal | Use a fresh shell with no running command. The typing trial inserts an x without sending Return. |
| VS Code or Slack | Use an untitled editor or a scratch draft. |

Select the action, click the preview to aim, or drag across it to set both
endpoints for a drag. Use **Run Trial** and keep the cursor still. For typing,
focus the scratch input in the target before returning to LinUI. The shortcut
trial sends Command-F. Check for the expected response in the target and repeat
any ambiguous trial. AX Press is a semantic click. CDP and SkyLight in this
harness exercise their existing pointer paths, so the keyboard cells for those
tiers are recorded as skipped.

**Frame changed** means the sampled pixels changed above the threshold after
delivery on a quiet baseline. Confirm the change matches the intended action,
particularly for double-clicks, menus, and browser focus changes. **No visible
response** can also mean the capture omitted a popup or stopped updating.
A dispatch acknowledgment by itself does not prove delivery. Cursor and focus
checks sample during the trial, so very brief changes between samples may be
missed.

Export the JSON from the panel or **Help › Export Debug Bundle**. Reports
accumulate in memory until LinUI quits. They contain app names, process and
window IDs, coordinates and aggregate pixel differences. Before picking a
production default, record the observed behavior for Chrome's link or button
and compare repeated trials across the matrix.

## Tuning options (PAS-3182)

The production tiers and defaults are unchanged until this matrix has been
run. The routing and geometry changes that still need evidence are listed
under **Show input diagnostics** in **Settings › Experimental**. Each one is
off by default and only applies while diagnostics are on. The enabled options
appear as `tuning=` in every trace line and as `tuning` in each report row, so
you can compare a cell with and without an option.

| Option | Changes |
| --- | --- |
| Use frame content rectangle | Draws the picture at ScreenCaptureKit's per-frame `contentRect`, interpreted either as pixels or as points × `scaleFactor`, instead of assuming a centered fit. LinUI ignores metadata outside the frame, with a different shape from the window, or that does not span the frame on either axis. |
| Map clicks for windows not on screen | Falls back to the window's own listing when it is missing from the on-screen list instead of skipping with `target-not-on-screen`. |
| Post SkyLight events without focus record | Keeps the SkyLight tier when `focus-without-raise-failed` would have skipped it. |
| HID system event source | Builds routed pointer events from `.hidSystemState` instead of no source. |
| Window-number postToPid for Chromium | Lets Chrome and Electron use the PID tier instead of skipping it as `chromium-pointer-unsupported`. |
| Capture as before PAS-3223 (CPU frames, 15 fps) | Captures the way LinUI did before the Metal frame path: each frame becomes a `CGImage` on the CPU and SwiftUI redraws it, 15 fps idle / 60 interacting, queue depth 3, automatic resolution. Streams pick it up when they start: press Try Again on a tile, or reselect the window in this panel. |

Without diagnostics, a click, release or scroll that is not delivered is still
shown in the picture's footer with the reason, so it never looks like a silent
no-op. Once the JSON shows that an option helps an app family, make it a
default for that family and remove the toggle.

## Frame path measurements (PAS-3223)

By default a stream hands ScreenCaptureKit's IOSurface-backed pixel buffer to
a Metal view (`Sources/LinUI/LiveMetalPicture.swift`), which wraps it as a
texture through `CVMetalTextureCache` with no CPU copy. New frames no longer
invalidate SwiftUI; only a size or metadata change does. Streams capture at
`SCCaptureResolutionType.best`, never larger than the window's own pixels
(`SCContentFilter.pointPixelScale`), in sRGB, at up to 30 fps idle and 60 while
interacting, with a queue depth of 5 because the view keeps the latest buffer.

The panel's Frames section shows, once a second, each running stream's path,
pixel size, arrival rate, capture-queue time per frame (`handler`), time from
the frame's timestamp to the main actor (`delivery`) and, on the Metal path,
main-actor time to encode a draw and how many frames were drawn. Each report
row also records them as `frameStats`.

To measure before and after on one build: animate the watched window (a
video or a scrolling page), note the Frames line and LinUI's CPU in Activity
Monitor, switch on "Capture as before PAS-3223", press Try Again, and note them
again.
