# iPhone Duo

Notes on how the iOS app lays out on iPhone Duo (iOS 27.1 and later). Checked
2026-11-14 with Xcode 27.2 and the iOS 27.2 iPhone Duo simulator.

## Screens

| State | Viewport (pt) | Layout |
|---|---|---|
| Folded, outer screen | 466×678 | Single column (`max-width: 800px`): canvas, then controls. Unchanged. |
| Inner screen, flat open | 951×669 landscape | 320 pt controls column beside the canvas. Unchanged. |
| Inner screen, book pose | 951×669, fold at x 455.5–495.5 | Controls on the left page, canvas on the right page, nothing in the fold. |
| Inner screen, laptop pose | 669×951 portrait, fold at y 455.5–495.5 | Single column, which scrolls across the fold. Unchanged. |

In the unchanged flat layout the canvas spans x 320–951, so in book pose a
loaded image (and the Upload/Change button and the animation dialog's buttons)
would sit on the fold. Equal halves fix that: the left page holds the brand,
Edit/Create, Mode, the sidebar and the status line; the right page holds the
action buttons and the canvas, which runs the full page height.

## How it works

- `Jankify/DuoBridge.swift` and `Jankify/duo-fold.js` are byte-for-byte copies of
  the shared bridge in `lukeslp/snippets` (`mobile-capacitor/duo-bridge`,
  f280ec2). Change the snippets copy first, then copy both files here.
- `JankifyWebView` creates the bridge before the web view, attaches it, and
  refreshes it on layout (`LayoutReportingWebView`), in `updateUIView`, and after
  each navigation. The shim reaches both Edit and Create.
- The page gets `data-duo-pose="book"` and `--duo-fold-*` on `<html>` only while a
  vertical fold crosses it. `index.html` scopes every book-pose rule to that
  attribute and to `min-width: 801px`, so the web, Android, other iPhones and
  iPads never match.
- The header's two groups (`.header-start`, `.header-end`) are `display: contents`
  everywhere else, so they don't change the flat layout.
- The scroll view keeps its automatic insets. That only affects the bottom edge,
  so the fold's x position in web view points matches CSS px.

## Checks

- Real simulator: Debug build with Xcode 27.2 on an iPhone Duo (iOS 27.2) sim,
  folded. The app launches through the SwiftUI `App` life cycle (scene-based,
  so TN3187's UIScene requirement is met without a manifest). The bridge logs
  `{"hinge":true,"status":"closed","angle":0}`. The outer screen matches `main`
  pixel for pixel.
- Inner screen, simulated: Playwright WebKit at 951×669 and 3x with the iOS
  native bridge stubbed. The fold reaches the page through the same `duo-fold.js`
  (`DuoFold._native`). Flat open matches `main` except the random seed in the
  status line. In book pose, no button, link, input, label or canvas overlaps
  x 455.5–495.5 (checked with and without a photo, and with the animation
  warning open).
- `xcodebuild test` (iPhone 17 Pro, iOS 27.2), `node --test JankifyTests/*.test.js`,
  and Android `:app:testDebugUnitTest` pass.

## Screenshots

`scripts/capture-duo.sh <udid> <outer|inner> <outdir> [path/to/Jankify.app]`
captures the App Store screens without taps. It needs a Debug build, because
the screens come from Debug-only launch arguments (`CaptureFixture` in
`Jankify/JankifyWebView.swift`). It refuses a capture that is the wrong size,
black, or the same as the screen before it, and flattens alpha.

- Outer (folded) screen: `--display=1`, 1398×2034. The set for 1.1.4 is in
  `fastlane/screenshots/en-US/iphone-duo-outer/`.
- Inner screen: unfold the simulator in Device Hub first, then run with
  `inner` (`--display=LCD-1`, 2853×2007 landscape or 2007×2853 portrait). Flat
  open shows the flat layout; Partially Open plus landscape shows book pose.

`fastlane deliver` reads only the files directly in `en-US/`, so it skips
these folders; upload them as iPhone Duo screenshots separately.

## Limits

- The simulator can't fold from the command line, so book pose has not been
  seen on the simulator or a device. To check: open the sim in Device Hub,
  choose Partially Open, rotate to landscape, and confirm controls left, canvas
  right.
- Create (the SpaceJank snapshot under `Jankify/Resources/Web/create/`) has its
  own layout and still puts its seed field, a mode tab and the canvas on the fold
  in book pose. It is unchanged here.
- Laptop pose keeps the scrolling single column.

## Rollback

Revert the commit that added this file. The bridge is additive, so removing it
returns the shell to its previous behavior.

## Side strip on the right (November 30, 2026)

The owner's report from a real Duo: "a side letterbox on the right on front
screen as well as unfolded". iOS reports a right safe area as tall as the
screen on the Duo: about 84 pt beside the corner camera on the folded front
screen, and about 85 pt beside the clock and status ring on the open inner
screen held sideways. `ContentView` kept the web view inside the side safe
area, so the page stopped short and an empty strip ran down the right.

- `ContentView.swift`: on a device with a hinge (`HingeProbe`, a
  `UIHingeInteraction` on an empty view) the web view also ignores the side
  safe areas. Every other device keeps them, so an iPhone on its side is
  unchanged (checked: pixel-identical).
- `scripts/sync-web.sh` adds `viewport-fit=cover` to the iOS page only, so the
  page can read the insets.
- `offline.css`: under `html[data-duo-status]` the page takes the full width and
  only the header, which sits level with the camera and status ring, keeps its
  controls inside the right inset (`.header-end` in book pose).

Checked on the iPhone Duo simulator (iOS 27.2, Debug builds of main and of
this change, posed with the simulator's posture control): folded front screen,
lying flat sideways and book pose, before and after. iPhone 17 Pro upright and
sideways match main. Not checked: the inner screen upright, Create, a loaded
image or the animation dialog on the Duo, and hardware.

