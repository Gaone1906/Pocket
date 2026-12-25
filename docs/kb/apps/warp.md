# WARP

A one-click switch for Cloudflare WARP. It has no panel: clicking it turns WARP on or off.

- **Catalog:** `id: "warp"`, symbol `cloud.fill`, no default shortcut (one can be assigned).
- **Dropdown:** the dropdown stays open on click (`keepsDropdownOpen`). The tile turns orange when WARP is on, and its label reads "WARP off", "Connecting", "WARP on", "Turning off", "WARP error" or "Not installed". Hovering shows the last error.
- **Menu bar:** if pinned there, the glyph is a filled cloud while WARP is on and an outline while it is off, in the normal label colour.
- **Only with Cloudflare's app:** the tile exists only while `/Applications/Cloudflare WARP.app` does. Without it, setup shows an **Install** button in WARP's row and WARP appears nowhere else.

## How it works

The switch is in `Sources/Pocket/WarpApp.swift` and the installer in `WarpInstaller.swift`; the tile's look is in `AppTile` (`Tray.swift`).

- `WarpStore.shared` runs `WarpTool.command` (`warp-cli` inside the Cloudflare app) on its own queue, never on the main thread. Each call is ended after 10 seconds.
- A click runs `connect` or `disconnect`, then reads `--json status` every 0.6 s, up to 20 more times, until WARP settles. Clicks during a switch are ignored.
- Status is also read at launch and whenever the dropdown opens. Only a pinned icon polls (every 20 s), so WARP changed from Cloudflare's own app is noticed there.
- `AppSpec.needs` says whether the app can exist. `Layout.syncAvailability()` runs at launch, when the dropdown opens, after an install and when `warp-cli` goes missing. It removes WARP and remembers its place in `layout.parked`, or puts it back there. WARP turned off in setup stays off.

## Installing from setup

1. `WarpInstaller` downloads the current package from `downloads.cloudflareclient.com`.
2. `spctl` must accept it with the origin `Developer ID Installer: Cloudflare Inc. (68WVV388M8)`; anything else is refused.
3. macOS asks for an administrator password once. The root script copies the package to a folder only root can write, checks the signature again and runs `installer`. Cancelling returns to the Install button.
4. WARP is added to the dropdown and Cloudflare's app opens, where the user accepts its terms. Pocket never accepts them.

## Testing

Post the `com.pranav.pocket.toggle` distributed notification with object `warp`, then compare `warp-cli status` with the `pocket warp` lines in `~/Library/Logs/pocket.log`.
