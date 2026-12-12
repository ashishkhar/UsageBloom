# Contributing to Usage Bloom

Bug reports, new providers, meter designs and accessibility fixes are welcome. For a large change, start a discussion in a [GitHub issue](https://github.com/ashishkhar/UsageBloom/issues) so other contributors can coordinate.

## Local workflow

1. Fork the repository. Clone your fork, create a topic branch and work from its root on macOS 13 or later.
2. Run `./scripts/test.sh`. It type-checks the Swift app, runs offline fixtures, exercises the Node server and verifies the checked-in downloads. Use Node.js 20 or later.
3. Change one behavior and add a test for it. Run `./build.sh` when changing the app. Quit an existing copy before launching `build/Usage Bloom.app`.
4. Open a pull request against `main`. Include the user-visible change, how you checked it, and any hardware or login you could not test. Use sample data for screenshots.

Avoid including generated installers or rerendered films in code-only pull requests. The release maintainer refreshes those files after review. Never commit local logins, private keys, API responses, real usage captures, visit logs, or deployment settings. Contributions to the source use the project's MIT license.

## Code map

| Area | Entry point | Notes |
| --- | --- | --- |
| Provider adapters | [Sources/Usage.swift](Sources/Usage.swift) | `UsageStore` reads a provider off the main thread. `Window` stores percent remaining, reset date and duration. |
| Preferences and top bar | [Sources/MenuMeters.swift](Sources/MenuMeters.swift) | `Preferences` derives visible providers. `MenuMeters` handles point geometry, color and accessibility text. |
| Dropdown | [Sources/Panel.swift](Sources/Panel.swift) | A SwiftUI view shared with the offline preview tool. |
| Touch Bar and Garden | [Sources/Art.swift](Sources/Art.swift) | The same Core Graphics renderer draws both. Keep caches bounded and avoid work when a surface is hidden. |
| App lifecycle | [Sources/main.swift](Sources/main.swift) | AppKit status item, polling, hardware availability, sleep and login. |
| Native previews | [scripts/preview/main.swift](scripts/preview/main.swift) | Static sample readings, exported at multiple scales. |
| Launch films | [film/video](film/video) and [film/score](film/score) | Swift renderers, motion cues and original stereo score. |
| Landing page | [site](site) | HTML, CSS, browser JavaScript and a dependency-free Node server. |

### Add a provider

Add a stable provider ID, labels, icon, colors, refresh cadence and adapter. Preserve the meaning of existing saved IDs. Keep credentials on the Mac and send each request only to the selected service. Treat absent limits as unknown. Never substitute zero or expose raw requests in logs. Provide fixtures for unavailable, partial, reset and exhausted windows. Check compact layouts and Touch Bar tap targets. The sample film and website use a curated four-provider cast and explicit dimensions, so update those only when changing the public demo.

### Add a menu bar style

Extend `MeterStyle`, define its width and implement its drawing in `MenuMeters`. Verify 0%, 100%, unavailable data, one to four providers, light and dark backgrounds, compact mode, and the accessibility label. Exercise view switching on Touch Bar hardware when available. Check the menu and popover on a smaller screen and with Reduce Motion enabled.

## Site and releases

- Run `node site/server.mjs` and open `http://127.0.0.1:3030`. Override `PORT` if needed. `node --test Tests/site.test.mjs` runs HTTP checks on a temporary port. For the optional browser pass, install Playwright in a Python virtual environment and run `python3 scripts/site-check.py` with Chrome installed.
- Tracking is off unless both `STATS_USER` and `STATS_PASS` are configured. If you operate a deployment, set `DATA_DIR` to a private directory outside the public tree. Use HTTPS, restrict origin access to your trusted proxy, and have the proxy replace client IP headers. Never serve this directory with a generic static file server. Update the site disclosure if your data handling changes.
- Before release, bump the version in [build.sh](build.sh) and the site. Run `./build.sh`, check the signature and both architectures, then verify the disk image with `hdiutil verify dist/UsageBloom.dmg`. Exercise a clean install and a v1 upgrade. Ad-hoc signing is separate from Apple notarization.
- Copy the two verified downloads and `SHA256SUMS.txt` from `dist` into `site/download` together. Run `./scripts/test.sh` again. Use fresh asset URLs for cached file changes. Validate a download and a seek into each film on the deployed site.
- Run `./film/make.sh art` for the illustrated stills and loops, `./film/make.sh menu` or `./film/make.sh touch` for a single cut. The default rebuilds all media. You need a macOS GUI session, Swift, FFmpeg with libx264, and cwebp. Frames are piped to the encoder. The script uses sample readings and does not query provider accounts.
