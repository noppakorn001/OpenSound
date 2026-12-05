# Changelog

## Unreleased

- Redesign the main window with native macOS controls that follow the system appearance and accent color, keeping the portrait size.
- Merge the Status and System tabs into one Settings tab, place battery levels beside a smaller product picture and replace the vertical EQ sliders with labelled horizontal rows.
- Show only the connection controls while disconnected, with connect progress, the failure reason and a Bluetooth Settings shortcut.
- Replace the Menu Bar menu with a panel that shows live progress, errors, battery, noise control, EQ preset and per-device Connect buttons; the Menu Bar icon reflects the connection.
- Show "Looking for paired headphones" while devices are still being listed instead of reporting that none are paired.
- Notify when the earbuds, charging case or headphones fall to 20% and 10%, once per threshold, with a **Low battery alerts** switch in Settings.
- Poll status every 5 seconds only while the window or Menu Bar panel is on screen, and every 60 seconds otherwise, so idle headphones receive far fewer Bluetooth requests.
- Replace the 1-second wake-up timer with one timer set for the next poll or reconnect attempt; the app no longer wakes while there is nothing to do.
- Stop decoding the 1254-pixel logo on every render, reducing idle memory by about 12 MB; builds bundle a 96-pixel copy.

## 0.4.2

- Poll only battery, ambient and EQ every 5 seconds without marking the interface busy; settings are re-read on demand.
- Publish device state only when it changes and cache derived settings and the product image to avoid redundant re-renders.
- Replace the 0.1 s worker wake-up loop with an event-driven run loop and make transport waits return on data arrival.
- Classify lost-link errors by type instead of matching message text, and make the worker stop flag atomic.
- Add a complete fork/contribution workflow, developer source map, support and community policies.
- Clarify MIT licensing for code and the owner-generated cow logo, and the unconfirmed rights of Sony product renders.
- Avoid stale Swift module-cache paths after moving a checkout.
- Support builds and source exports without Sony product imagery.
- Export only tracked, allowlisted, privacy-checked source files and add export regression tests.

## 0.4.1

- Edit left/right button and touch actions together, then apply one complete preset list.
- Confirm both returned values, check per-key availability and preserve unselected keys.
- Restore the previous pair after a rejected or partially confirmed transaction; explain rejected combinations without Playback control.
- Show pending values, current device values and apply results in the control card.
- Verify six basic preset combinations on WF-1000XM4 firmware 2.3.1, including right Ambient, Volume and No function, with original settings restored.

## 0.4.0

- Package a verified drag-to-Applications DMG with a fixed Finder layout, SHA-256 checksum and installation guide.
- Automatically reconnect to the previously selected headset with bounded retry backoff.
- Pause retries while the Mac sleeps and resume discovery after wake.
- Respect manual Disconnect and the Automatically Reconnect preference.
- Continue connection monitoring while an EQ draft is open; reconnect does not replay old ANC/EQ values.
- Close a stalled control session after mandatory reads fail so reconnect can establish a fresh session.
- Prepare the public source repository with MIT notices, CI, contribution/security policies, issue templates and an explicit compatibility matrix.
- Add the cow logo and four real interface screenshots to the README and interface guide.
- Check public files, reachable Git history, PNG metadata and commit emails with a local pre-push hook and CI privacy guard.

## 0.3.0

- Rename the app to OpenSound and add Menu Bar quick controls.
- Add hardened runtime signing, diagnostic log protections, parser/response validation and security regression tests.

## 0.2.0

- English portrait interface, user-selected cow app icon and model-specific product renders.
- Add capability-directed system settings, voice guidance, touch assignment, multipoint and device information.
- Confirm core ANC/EQ and nine additional setting writes/restorations on WF-1000XM4 firmware 2.3.1; retain right-touch reassignment as a known limitation.
