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
