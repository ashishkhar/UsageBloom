# Usage Bloom

See how much Claude, Codex, Cursor and Gemini quota you have left without leaving the app you’re working in. Usage Bloom is a native macOS app for the menu bar, the MacBook Pro Touch Bar, or both.

[Download for Mac](https://bloom.vulnsocial.com/download/UsageBloom.dmg) · [Try the interactive preview](https://bloom.vulnsocial.com) · [Menu bar film](https://bloom.vulnsocial.com/media/menu-v2.mp4?v=2.0.1) · [Touch Bar film](https://bloom.vulnsocial.com/media/touch-v2.mp4?v=2.0.1)

![Usage Bloom showing four sample readings in the menu bar and on the Touch Bar](media/usage-bloom-both.png)

## Install

Requires macOS 13 or later. The download includes Apple silicon and Intel builds. You can use the menu bar on a Mac without a Touch Bar.

1. Open the [DMG](https://bloom.vulnsocial.com/download/UsageBloom.dmg) or [ZIP](https://bloom.vulnsocial.com/download/UsageBloom.zip) and move **Usage Bloom** to Applications.
2. This distribution is ad-hoc signed and has no Apple notarization. Review the [SHA-256 checksums](site/download/SHA256SUMS.txt) and source before opening it. If macOS blocks the app and you decide to trust it, **System Settings → Privacy & Security → Open Anyway** is available after the first attempt. You can also [build from source](#build).
3. Open the app and click the meters near the clock. Under **Show in**, choose **Menu Bar**, **Touch Bar** or **Both**. Touch Bar options require supported hardware. Touch Bar mode leaves a small flower in the menu bar for settings.
4. Open **Customize** to choose providers, usage windows, numbers, appearance and login behavior. The app remembers your choices. Turning off a provider stops its scheduled refreshes.

Fresh installations start in Menu Bar mode. Existing Touch Bar users start with Both when upgrading from v1. If space is tight near the camera notch, choose Rings and turn off percentages. Reopen Usage Bloom from Finder to recover the controls if an item is hidden.

## Read the meters

<img align="right" width="274" alt="Usage Bloom dropdown with percentages and reset countdowns" src="media/panel.png">

- **Rings** show the available fraction around each provider’s icon.
- **Garden** brings the Touch Bar vines to the menu bar. Animation targets 30 fps, can be switched off and pauses for Reduce Motion and Low Power Mode.
- **Blooms** light up one petal per ten percentage points.
- **Bars** compare providers with horizontal gauges.
- **Numbers** show the provider icons and exact rounded percentages.

By default, each icon has two percentages. **H** (session) is above **WK** (week). Cursor uses **CUR** and **OTH** for its two model pools, or one **MO** reading for a monthly limit. A dash means that window is unavailable.

In **Customize**, turn off **Stack both windows** to show one percentage or disable **Show percentages** for compact meters. **Meter window** controls which reading the graphic and single percentage follow. Choose **Primary**, **Secondary** or **Lowest left**. If only one reading is available, the graphic follows it. Click a provider name to open its app. Hover over a reading for the reset date and even-spending target.

On the **Touch Bar**, the vine tracks the session and the translucent band tracks the week. The sun and moon mark an even spending pace. Coral means usage is ahead of that pace. A flower wilts below 15% and blooms again when the quota resets. Tap a section to launch its provider. Apple’s controls stay available.

<br clear="right">

![The Touch Bar reading Claude, Codex, Cursor and Gemini](media/touch-bar.png)

## Data and permissions

| Provider | Source | What the two readings mean | Refresh |
| --- | --- | --- | --- |
| Claude | Claude Code sign-in, then local T3 cache if available | Five-hour and weekly | 60 s |
| Codex | Codex sign-in under `CODEX_HOME` or `~/.codex` | Primary and secondary, depending on the plan | 120 s |
| Cursor | Cursor desktop session, then local T3 cache if available | Cursor models and other models in the billing cycle, or a single monthly limit | 120 s |
| Gemini | Antigravity CLI with an active login | Gemini session and weekly pools | 30 s |

These are unofficial integrations. Provider changes, plan type, expired sessions and API-key-only setups can make readings unavailable. The panel identifies the data source. An unavailable value is shown as a dash. After a failed refresh the last direct reading can remain for up to 15 minutes. Resets are estimated from the provider’s timestamp until the next reading.

The app queries enabled providers directly. There is no Usage Bloom account or telemetry service in the app. macOS may request Keychain access for Claude Code or Cursor Safe Storage. You may decline. The refresh arrow retries a declined Cursor prompt. Accessibility is only requested when using the Touch Bar’s software Esc key. The Touch Bar integration uses private macOS interfaces that may change with OS updates.

Diagnostics stay in `~/Library/Application Support/Usage Bloom/usage-bloom.log`. To uninstall, disable **Open at login** in Customize, quit, then remove the app. If needed, remove the diagnostic folder and the login item at `~/Library/LaunchAgents/dev.usagebloom.touchbar.plist`.

## Build

Use a Mac with the Xcode Command Line Tools and a recent Swift compiler. The app has no package dependencies. Run these commands from the repository root.

```sh
./build.sh
open "build/Usage Bloom.app"
```

Quit any running copy first. The build produces a universal app and writes the DMG, ZIP and SHA-256 manifest to `dist/`. To build only for development without packaging, run the following.

```sh
mkdir -p build
swiftc -o build/UsageBloom Sources/*.swift -framework AppKit
build/UsageBloom --bench 120
```

## Tests and development

```sh
./scripts/test.sh            # macOS, Swift and Node.js 20+
node --test Tests/site.test.mjs
node site/server.mjs         # http://127.0.0.1:3030
./scripts/previews.sh        # generate native previews from sample data
./film/make.sh               # both films, illustrated stills and site loops
```

Tests run without provider sign-ins. The optional `python3 scripts/site-check.py` check requires Python Playwright and Google Chrome. Film exports also require FFmpeg with libx264 and the WebP command-line tool `cwebp`.

The standalone site has tracking disabled by default. The hosted site separately logs visits and downloads as described in its footer. See [hosting notes](CONTRIBUTING.md#site-and-releases) before deploying.

## Media and contributions

The [media folder](media) includes full-resolution films, product stills and screenshots with sample readings. The [film sources](film) draw the product with the same renderers as the app. The score is synthesized in Swift.

[Report a bug](https://github.com/ashishkhar/UsageBloom/issues) or [contribute a feature](CONTRIBUTING.md). Source code is available under the [MIT license](LICENSE). Fonts and provider assets are covered separately in [third-party notices](third-party/README.md).
