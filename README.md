# Dawck 4.0 “Éire”

A dock for the Mac — and a replacement for its own. Dawck puts any number of
docks on any edge of any display, fills them with apps, websites, deep links
and live widgets, and dresses them in five styles that each work in light and
dark. It can also stand in for the system Dock entirely, on every display,
built from the Dock's own apps.

Formerly DockCraft.

## What's new in 4.0

**Replace the Dock.** One click hides the system Dock and shows a Dawck dock
on every display, built from the Dock's own pinned apps, the apps that are
running, its folders and the Trash — with your widgets, websites and links
alongside. Keep in Dock, Remove from Dock, dragging to reorder and dropping
apps onto it all write straight back to the real Dock, so the two never drift
apart. The Dock comes back exactly as it was when you turn replacement off,
and — unless you say otherwise — whenever Dawck quits, so a Mac is never left
without a Dock.

**Five styles, in light and dark.**

| Style | Look |
| --- | --- |
| Liquid Glass | Apple's own glass on macOS 26+, clear or frosted, optionally tinted; a close custom glass before that. |
| Soft Vibrancy | The frosted, quiet material of the Mac before Liquid Glass. |
| Material | Tonal surfaces from a seed colour, themed (duotone) app icons, pill indicators — after Android on Pixel. |
| Classic | A smoked or pearl shelf with a glossy top edge and a hairline — the Aqua-era Dock. |
| Gradient | Your palette, painted edge to edge. |

Thirteen curated presets cover them (Liquid Glass, Liquid Clear, Liquid
Lagoon, Soft Vibrancy, Vibrant Dusk, Material You, Material Sage, Classic
Smoke, Classic Pearl, Aurora, Sunset, Midnight, Paper). Every look has a few
knobs that matter — colour strength, opacity, corners, padding, edge light,
pointer shine, shadow, glow, icon style (original, themed, mono) and widget
backing — and can be saved and given to individual docks.

**Websites and deep links.** Websites are their own kind of tile: type an
address (or drag a link from a browser onto a dock), choose which browser
opens it, and Dawck fetches the site's icon once and keeps it. Deep links come
with a gallery — System Settings panes, Apple's apps, and popular apps with
URL schemes — next to Shortcuts, shell commands and AppleScript.

**Widgets, now wide.** All 22 widgets can take one slot or two, with wide
layouts that show more (a week strip beside the date, a ring beside a gauge,
title and artist beside Now Playing).

**Desktop widgets.** Dawck comes with a macOS desktop widget that shows any of
your docks on the desktop; its tiles open apps, websites and links through
Dawck.

**A new settings window,** in the spirit of the Mac before Liquid Glass —
grouped forms, a vibrant sidebar with coloured icons — with Liquid Glass
touches where the OS has them, and a live, hoverable preview of every dock
over a wallpaper.

## Everything else

- **Many docks**, each pinned to a display (by its hardware UUID, so it
  returns after a monitor is unplugged) and an edge, positioned along it,
  floating or edge to edge, above windows or on the desktop — or on every
  display at once.
- **Tiles**: apps and folders (grid, list or fan, with Quick Look previews),
  websites, deep links and actions, widgets, spacers, file trays, app groups
  and the Trash. Live Calendar and Clock icons; launching apps bounce; a
  running app with no windows gets a new one, as with the real Dock.
- **Content modes**: your own tiles, running apps only, apps on this Space, or
  the system Dock's apps.
- **Behaviour**: magnify, lift, tilt or glow on hover; dot, pill, ring or glow
  indicators; collapse to a button or hide until the pointer reaches the edge;
  step aside for full-screen apps or covering windows; a global show/hide
  shortcut per dock; Edit mode and locking.
- **Drag and drop**: onto an app to open with it, onto a folder to move (⌥
  copies), onto a tray to park, onto the Trash to throw away, onto the dock to
  pin; drag a tile off to remove it.
- **System Dock settings**, and “make my docks match the Dock's size”.
- **Profiles** of whole setups, exportable as JSON; imported profiles arrive
  safe — every number clamped, app tiles can't pose as other apps, and actions
  stay off until approved.
- **Backups** daily when something changed, or on demand.
- **Menu bar** item for every dock, profile and tile.

## Lighter by design

Docks are Core Animation layers, not views: hovering moves textures that
already exist, and a display link runs only while magnification eases. Every
data source — CPU, battery, volume, players, network, window positions — runs
only while a visible dock needs it, prefers system notifications to timers,
and lines its timers up with what it shows. A dock at rest costs nothing.

## Permissions and safety

Dawck asks for no permissions up front. It reads window frames and owners
(never contents or titles), so macOS never asks for Screen Recording or
Accessibility. Global shortcuts use the Carbon hot-key API. Apple Events are
sent only when you click something that controls another app. Network use is
limited to the icon of a website you add, and the Weather and public IP
widgets (open-meteo.com, api.ipify.org), only while placed.

Development builds (any bundle identifier other than `com.matanlevi.Dawck`)
refuse to touch the real Dock, so experiments can't disturb your setup.

## Requirements

macOS 14 or later. Liquid Glass needs macOS 26; following the system's
clear/tinted glass setting needs macOS 27. Desktop widgets need Dawck in
`/Applications`, opened once.

## Installing

Download `Dawck-4.0.dmg`, drag Dawck to Applications, then right-click it →
**Open** the first time (the build is ad-hoc signed, not notarized).

## Building

Requires Xcode 26 (Xcode 16 builds too, without Liquid Glass) and
[XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
xcodegen generate
open Dawck.xcodeproj
```

Tests:

```bash
xcodebuild -project Dawck.xcodeproj -scheme Dawck -destination 'platform=macOS' PRODUCT_BUNDLE_IDENTIFIER=com.matanlevi.Dawck.dev test
```

Disk image:

```bash
./scripts/build-dmg.sh
```

Every push builds on GitHub Actions (macOS 26 and 15), runs the tests and
uploads the disk image as an artifact.

## Layout

| Folder | What's in it |
| --- | --- |
| `Dawck/Model` | Docks, tiles, widgets, styles, profiles — all forgiving `Codable` that loads 3.0 data |
| `Dawck/Stores` | Persistence, backups, the desktop-widget bridge |
| `Dawck/Engine` | The dock renderer: geometry, plates, tile art, the view, the controller, the manager |
| `Dawck/Services` | The system Dock (reading, editing, replacing), actions, website icons, workspace watchers, hot keys, audio |
| `Dawck/Widgets` | Widget data and faces |
| `Dawck/Interface` | The settings window and welcome tour |
| `DawckWidgets` | The WidgetKit extension |
| `Shared` | What the app and the extension share |

## License

MIT — see [LICENSE](LICENSE).
