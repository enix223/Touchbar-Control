# TouchBar Control

A lightweight macOS menu-bar (system tray) app for MacBook Pro Touch Bar backlight control.
It fixes the two Touch Bar flicker problems and lets you set the brightness yourself:

- **Flicker in low light / on wake:** macOS auto-brightness drops the Touch Bar to ~2–5%
  (~20 nits) in a dark room, a low-voltage region where aging OLED panels flicker. With
  *Keep brightness fixed* on, the app disables auto-brightness **for the Touch Bar only**
  and holds your chosen level, including a ~3 s high-frequency pass after wake so macOS
  cannot ramp through low brightness while the ambient sensor settles.
- **Idle flicker / glow:** when idle, macOS steps the panel `1 → 2 → 4` (`DFRDimmingStep`),
  where step 4 is a low-power "off" state in which faulty panels glow or flash even though
  `DFRDisplayState` still reads 2. The idle guard lifts step 4 back to the dimmed step
  (rendering has already stopped, so the bar stays black) and restores step 1 when you
  touch a key — it never powers the panel on and leaves normal sleep behavior intact.

Tested on **MacBook Pro 13-inch (M1, 2020 — `MacBookPro17,1`)** running **macOS 27.3**.
Built for Touch Bar MacBook Pros in general (Apple Silicon or Intel/T2 with a DFR display);
it exits gracefully on Macs without a Touch Bar. Requires macOS 13 or later.

![TouchBar Control — Touch Bar brightness in your menu bar](docs/images/hero.png)

## Features

- **Menu-bar tray app** (`LSUIElement`, no Dock icon) with a sun icon.
- **Brightness slider 5–100%**, live percentage/nits/panel state, and quick presets
  (60 / 75 / 90 / 100%).
- **Keep brightness fixed** — locks the Touch Bar to the slider level; ignores ambient
  light and re-applies after sleep/wake, system drift, or macOS re-enabling auto-brightness.
- **Prevent idle flicker** — guards the low-power idle step 4 (works in automatic mode too).
- **Restore Automatic** — hands the Touch Bar back to macOS auto-brightness. Quitting the
  app also restores automatic brightness.
- **Launch at Login** toggle (via `SMAppService`).
- **Safe by construction** — every write is verified to target the DFR display
  (`CBDisplayType == 3`, display ID ≥ 2); the Retina screen, external monitors, F1/F2 keys
  and display auto-brightness are never touched.
- **Localized UI** — English (`en-US`) and Simplified Chinese (`zh-Hans` / `zh-CN`), following
  your Mac's language; per-app override available in System Settings.
- **Companion CLI** in the same binary for scripting and diagnostics (CLI output stays in English).

## Install

Build and copy the app to `/Applications`:

```sh
make install                                  # builds release, installs to /Applications
open "/Applications/TouchBar Control.app"
```

Or run it straight from the build directory:

```sh
make run
```

Look for the **sun icon** in the menu bar. On first launch the app fixes the Touch Bar at
**80%** with the idle guard enabled; click the icon to change it.

Uninstall: `make uninstall` (turn *Launch at Login* off in the popover first).

Requirements to build: Xcode / Command Line Tools with Swift 5.9+ (Xcode 15 or newer).
The build signs the app with the local Apple Development certificate
`Apple Development: Guan Yuan YU (UL85A22875)` (team `N9HG25YR8L`) by default. Pass
`SIGN_IDENTITY=-` to make an ad-hoc signed build instead, or pass another identity name:

```sh
make install SIGN_IDENTITY=-
make install SIGN_IDENTITY="Apple Distribution: GuanYuan Yu (N9HG25YR8L)"
```

> **Certificate note:** the login keychain holds two certificates named
> `Apple Development: Guan Yuan YU (UL85A22875)`: an older one that expired on
> 2026-12-08 (SHA-1 `4A58…AF3C`) and the renewed one valid 2026-06-02 → 2027-06-02
> (SHA-1 `9C92…1395`, the same certificate as `~/Downloads/development.cer`).
> `codesign` automatically selects the unexpired certificate; the older expired one can
> be removed from Keychain Access if it gets in the way. Local builds are **not notarized**;
> see [Direct distribution](#direct-distribution-notarized-dmg--zip) for signing with a
> *Developer ID Application* certificate and shipping to other Macs.

## Direct distribution (notarized DMG / ZIP)

The app cannot go on the Mac App Store (it uses private APIs), but it can be distributed
directly — signed with a **Developer ID Application** certificate, hardened runtime,
notarized by Apple, and stapled so Gatekeeper accepts it on other Macs.

### One-time setup

1. **Create a Developer ID Application certificate.** In Xcode: **Settings… → Accounts →
   select team `N9HG25YR8L` → Manage Certificates… → `+` → Developer ID Application**.
   (Or on developer.apple.com: Certificates → `+` → Developer ID Application → upload a
   CSR and double-click the downloaded `.cer`.) Confirm it is installed:
   ```sh
   security find-identity -v -p codesigning | grep "Developer ID Application"
   ```
2. **Create an app-specific password** for your Apple ID at appleid.apple.com →
   Sign-In and Security → App-Specific Passwords (for example, name it "TouchBar
   notarization").
3. **Store the notarization credentials** in your login keychain. The password is
   requested through a secure prompt and is never written to the repo:
   ```sh
   make notary-login APPLE_ID=you@example.com
   # equivalent to:
   xcrun notarytool store-credentials "touchbar-notary" --team-id N9HG25YR8L --apple-id you@example.com
   ```

### Build and notarize

```sh
make dist
```

This runs `Scripts/distribute.sh`, which:

- builds a **universal** release (`arm64` + `x86_64`, macOS 13+)
- signs `TouchBar Control.app` with the Developer ID Application identity, hardened
  runtime (`--options runtime`) and a secure timestamp
- zips the app and submits it to Apple's notary service (`xcrun notarytool`, usually
  1–5 minutes), then staples the ticket into the app
- creates and signs `TouchBarControl-<version>.dmg` (app + Applications symlink),
  notarizes it, and staples the disk image
- verifies the results with `codesign`, `stapler` and `spctl` (Gatekeeper)

Outputs in `dist/`:

```
dist/TouchBar Control.app
dist/TouchBarControl-<version>.zip
dist/TouchBarControl-<version>.dmg
```

Attach the `.dmg` (and/or `.zip`) to a GitHub Release, a website, or a Homebrew cask.
Users open the DMG, drag *TouchBar Control* into Applications, and Gatekeeper accepts it
without warnings.

Useful options:

```sh
make dist-package                        # sign + package, skip Apple submission (testing)
Scripts/distribute.sh --help
Scripts/distribute.sh --identity "Developer ID Application: Name (TEAMID)" --profile touchbar-notary
```

On failure the script prints Apple's issues and writes the full log to
`dist/notary-*.log.json`. Bump `CFBundleShortVersionString` in `Resources/Info.plist`
before cutting a new release.

### GitHub Actions

`.github/workflows/build-dmg.yml` runs the same `Scripts/distribute.sh` on GitHub's
macOS runners for pushes to `main`, pull requests, manual runs and **published GitHub
Releases**. It uploads the DMG, ZIP and `SHA256SUMS.txt` as workflow artifacts, and when
a release is published it attaches them to that release as assets (`gh release upload
--clobber`). Without signing secrets the build is ad-hoc signed (not notarized).

For notarized builds, add these repository secrets (Settings → Secrets and variables →
Actions):

| Secret | Value |
|---|---|
| `DEVELOPER_ID_CERT_BASE64` | base64 of the Developer ID Application certificate + private key exported from Keychain Access as `.p12` (`base64 -i DeveloperID.p12 \| pbcopy`) |
| `DEVELOPER_ID_CERT_PASSWORD` | the `.p12` export password |
| `NOTARY_APPLE_ID` | your Apple ID email |
| `NOTARY_PASSWORD` | the app-specific password from the one-time setup |
| `NOTARY_TEAM_ID` | optional; defaults to `N9HG25YR8L` |

## Using the panel

![How to use TouchBar Control in five steps](docs/images/how-to-use.png)

**Tray icon states** — look for the sun in your menu bar:

![Tray icon: filled sun means fixed, outline sun means automatic](docs/images/menubar-icons.png)

Click the sun icon in the menu bar:

| Control | What it does |
|---|---|
| Slider / presets / big % | Sets Touch Bar brightness (5–100%). Any manual change turns *Keep brightness fixed* on. |
| Keep brightness fixed | Disables Touch Bar auto-brightness and keeps re-applying the chosen level. Turn it off to hand control back to macOS (same as *Restore Automatic*). |
| Prevent idle flicker | Keeps the panel out of low-power step 4 after idle; independent of the brightness lock. |
| Launch at Login | Registers the app as a login item (`SMAppService`). |
| Restore Automatic | Returns to macOS auto-brightness. |
| Quit | Quits the tray app and restores automatic Touch Bar brightness. |

![Fixed vs. Automatic mode](docs/images/fixed-vs-auto.png)

**Fixed** locks your level and stops macOS from dimming the panel in low light;
**Automatic** hands control back to macOS. Any slider move or preset tap switches back to
Fixed. The tray tooltip shows the current target.

Settings (`targetPercent`, `holdEnabled`, `preventIdleFlicker`) are stored in the
`com.enix.touchbarcontrol` defaults domain, so the CLI and the running app stay in sync.

## Command line

The app executable doubles as a CLI. Run it from inside the bundle:

```sh
TBC="/Applications/TouchBar Control.app/Contents/MacOS/TouchBarControl"

"$TBC" --status                        # live brightness, nits, auto state, dimming step
"$TBC" --set 80                        # fix brightness at 80% (also updates the running app)
"$TBC" --restore                       # restore macOS auto-brightness
"$TBC" --prevent-idle-flicker off      # disable / enable the idle guard
"$TBC" --login on                      # enable / disable Launch at Login
"$TBC" --show                          # open the tray popover
"$TBC" --quit                          # quit the tray app (restores auto-brightness)
"$TBC" --help
```

`--set`, `--restore` and `--prevent-idle-flicker` update the saved settings and notify the
running tray app via `DistributedNotificationCenter`, so you can bind them to shortcuts.
Values passed to `--set` are clamped to 5–100.

## Localization

The app UI ships in **English (en-US)** and **Simplified Chinese (zh-Hans / zh-CN)** and
follows your Mac's language list automatically. To pick a language for just this app, open
**System Settings → General → Language & Region → Applications → `+` → TouchBar Control**
and choose **简体中文** or **English**, then reopen the app (in Chinese: **系统设置 → 通用 →
语言与地区 → 应用程序 → `+` → TouchBar Control**).

- `Resources/en.lproj/Localizable.strings` — base table (English source text is the key)
- `Resources/zh-Hans.lproj/Localizable.strings` — Simplified Chinese translations
- `Sources/TouchBarControl/L10n.swift` — `L10n.t("…")` for plain strings and
  `L10n.format("%ld nits", …)` for `%ld` / `%%` format strings
- `Resources/Info.plist` lists `en` and `zh-Hans` under `CFBundleLocalizations`

Missing translations fall back to English, so unbundled dev builds still show English.
CLI output stays in English for stable scripting. To add a language, copy
`Resources/en.lproj` to a folder like `Resources/ja.lproj`, translate the values (keeping
format specifiers intact), and add its code to `CFBundleLocalizations` in `Info.plist`.

## How it works

macOS has no public Touch Bar backlight API. `TouchBarKit` (Objective-C) loads two private
frameworks with `dlopen` and calls them through `objc_msgSend`:

- **`CoreBrightness.framework` → `BrightnessSystemClient`**
  - Finds the DFR display via `DFRBrightnessClient.getDFRDisplayID` and cross-checks
    `CBDisplayType == 3` (fallback: scan `CBDisplayList` for a type-3 display with ID ≥ 2).
  - Reads/writes `DisplayBrightnessAuto` and `DisplayBrightness = { Brightness: … }` with
    `setProperty:withKey:andDisplay:` / `copyPropertyForKey:andDisplay:`.
- **`DFRBrightness.framework` → `DFRBrightnessClient`**
  - `getDimmingStep` reads `DFRDimmingStep` (1 = active, 2 = dimmed, 4 = low-power off).
  - `dimToStep:withPeriod:` drives the idle guard: `4 → 2` when the low-power step is seen,
    and `2 → 1` if `HIDIdleTime` (from `IOHIDSystem`) shows user input while lifted.
- **Event sources:** `com.apple.DFRBrightness.displayStateUpdate` Darwin notification
  (wrapped in `TouchBarKit` because current SDKs hide `notify_*` from Swift), plus
  `NSWorkspace` sleep/wake/screen-sleep notifications.
- **Polling budget:** the idle guard runs at 4 Hz; brightness enforcement at 2 Hz (with an
  ~8 Hz, 25-tick / ~3 s burst after wake/launch); the full status snapshot is refreshed at 2 Hz only
  while the popover is visible, with a 4 s fallback for the tray icon. Measured idle usage
  on MacBookPro17,1 / macOS 27.3 is ~0.2% CPU, ~11 MB RAM, energy impact ~0.2.
- **Safety:** writes are refused unless the display is verified as `CBDisplayType == 3`
  and ID ≥ 2. The app never calls `turnOn`/`turnOff` and skips all work while the main
  display is asleep or the lid is closed.

### Why not pre-idle `dimToStep:1` like older tools?

On current macOS the idle ladder is `1 → 2 → 4`; step 4 is the low-power state that
flickers. Snapping step 2 back to 1 lets the panel reach step 4 and flicker. Lifting 4 back
to 2 keeps the panel in the already-stopped-rendering dimmed state, so it behaves like a
normal sleeping Touch Bar without the glow/flash. The brightness lock separately prevents
the low-ambient-light flicker (the low-voltage region at ~2–5% brightness).

## Limitations

- Relies on private Apple frameworks; a future macOS update can change method names or
  behavior. The app fails soft (shows *Unavailable* / *not detected*) rather than guessing.
- The idle guard works around the hardware fault; it does not repair the OLED panel. If the
  panel also flickers while actively showing buttons at normal brightness, that is a
  hardware issue (Apple Diagnostics may report `DFR001`).
- Holding a high brightness increases OLED wear and power draw slightly compared with
  auto-brightness. 60–80% is plenty; 100% is available if you prefer.
- Local builds (`make install`) are signed with the Apple Development certificate and are
  **not notarized**. For other Macs, use `make dist` (Developer ID Application certificate
  plus a notarytool profile), which produces a notarized, stapled DMG/ZIP that Gatekeeper
  accepts. For an ad-hoc local build, use `make install SIGN_IDENTITY=-`.
- Launch at Login uses `SMAppService.mainApp` and expects the app to stay in `/Applications`.
  If registration fails, the popover shows the error.

## Project layout

```
Package.swift                    SwiftPM package (macOS 13+): TouchBarKit + TouchBarControl
Sources/TouchBarKit/             Objective-C bridge to CoreBrightness / DFRBrightness
Sources/TouchBarControl/
  main.swift                     Entry point: CLI dispatch, single-instance check, NSApp
  AppDelegate.swift              Menu bar app delegate, cross-process notifications
  TouchBarModel.swift            Settings, timers, wake burst, idle guard, enforcement
  ControlPanelView.swift         SwiftUI popover UI
  StatusBarController.swift      NSStatusItem + NSPopover
  AppSettings.swift              Shared defaults suite and notification names
  LaunchAtLogin.swift            SMAppService wrapper
  L10n.swift                     Localization helper (English keys, bundle lookup)
  CLI.swift                      --status / --set / --restore / ... commands
Resources/Info.plist             LSUIElement app bundle metadata + CFBundleLocalizations
Resources/AppIcon.icns           Generated app icon
Resources/en.lproj/              English strings (Localizable.strings)
Resources/zh-Hans.lproj/         Simplified Chinese strings (Localizable.strings)
Scripts/make_icon.swift          Renders AppIcon-1024.png (then sips + iconutil)
Scripts/distribute.sh            Universal build, Developer ID sign, notarize, staple, DMG/ZIP
Makefile                         build / run / install / uninstall / dist / clean
docs/images/                     README screenshots (hero, how-to-use, fixed-vs-auto, tray icons)
dist/                            Distribution artifacts (created by make dist; gitignored)
```

### Development

```sh
swift build                              # debug build
swift build -c release                   # release build
make build                               # assembles build/TouchBar Control.app
make dist-package                        # sign + package dist/ without notarizing
swift Scripts/make_icon.swift            # regenerate build/AppIcon-1024.png
```

Regenerating `AppIcon.icns` after changing the script: run `make_icon.swift`, then use
`sips -z` to populate an `.iconset` (16, 32, 128, 256, 512 and `@2x` sizes) and
`iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns`.

## References

Private-API behavior and hardware notes were informed by these open-source projects:

- [m11234/TouchBarFullBrightness](https://github.com/m11234/TouchBarFullBrightness) — CoreBrightness display-ID targeting, wake burst, and sleep/wake handling on the same MacBookPro17,1.
- [Lykoi18/NoFlickerBar](https://github.com/Lykoi18/NoFlickerBar) — the `1 → 2 → 4` dimming-step ladder and the `4 → 2` / restore-on-input idle guard.
- [yuracopper/touchbar-control-bright](https://github.com/yuracopper/touchbar-control-bright) and [a00331111/TouchBrightness](https://github.com/a00331111/TouchBrightness) — additional documentation of the DFR/CoreBrightness private APIs.
