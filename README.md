# MouseExclusionZone

A tiny macOS menu-bar agent that stops the cursor from reaching the bottom edge
of your non-main displays. macOS relocates the Dock to whichever display has the
cursor pressed against its bottom edge; on multi-display setups this makes the
Dock jump around, and it can get stuck refusing to move back to the main display
(requiring a trip to System Settings). By keeping the cursor a couple of points
above those edges, the Dock never relocates and the bug never triggers.

The main display's bottom edge is left fully usable, so the Dock works there as
normal.

## How it works

A session-level `CGEventTap` intercepts mouse-moved/dragged events. For each
non-main display it precomputes the bottom-edge x-spans that are *exposed* (have
no other display positioned below them, so the cursor can't navigate downward
off them anyway). When the cursor enters one of those spans within `edgeInset`
points of the bottom, its Y is clamped. Modifying the event location (rather than
warping the cursor) keeps the hardware and on-screen cursor in sync and ensures
the WindowServer never sees the cursor at the edge.

The block plan is recomputed automatically whenever the display arrangement
changes.

## Build & install

```sh
make app        # build MouseExclusionZone.app in the project dir
make install    # copy it to ~/Applications
make run        # build and launch
```

On first launch it will ask for **Accessibility** permission (required to create
the event tap). Grant it in System Settings > Privacy & Security > Accessibility,
then the agent starts clamping automatically (it polls until the switch flips).

Always launch via `open` / `make run`, not by running the binary directly from a
shell. A binary run from a terminal inherits the terminal as its TCC
"responsible process", so the granted Accessibility permission silently won't
apply.

## Menu

- **Pause / Resume** clamping.
- **Edge Margin** how many points to reserve above the bottom (default 2). If the
  Dock still relocates on some display, bump this up.
- **Start at Login** registers the app via `SMAppService` (install to a stable
  path first, e.g. `make install`).
- **Quit**.

## Logs

The app logs lifecycle events, the computed block plan, and clamp engage/release
transitions to `~/Library/Logs/MouseExclusionZone.log`. It never logs per mouse
event: the event-tap callback runs inline in the HID delivery path, so per-event
work there would back up the queue and freeze input.

```sh
make logs    # tail -f the log file
```

## Watchdog

A safety watchdog is available for development: set `MEZ_WATCHDOG_SECONDS` to a
positive number and the process hard-kills itself after that many seconds, so a
buggy tap that wedges input self-recovers. It is off by default. Because `open`
does not forward shell env vars, enable it for a GUI launch with:

```sh
launchctl setenv MEZ_WATCHDOG_SECONDS 60   # then relaunch; unset to disable
```

## Signing

`make app` signs with a stable Developer ID identity by default (see `SIGN_ID` in
the Makefile) so the granted Accessibility permission survives rebuilds. macOS
keys the grant on the cert/team + bundle id, not the per-build code hash. Build
ad-hoc instead with:

```sh
make app SIGN_ID=-
```

Note that ad-hoc signatures change every build, so macOS forgets the
Accessibility grant after each rebuild.
