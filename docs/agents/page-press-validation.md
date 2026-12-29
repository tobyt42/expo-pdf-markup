# Page press validation (#198)

The automated suites exercise the page-press path on iOS, Android and web. The
following device checks were performed on 2026-12-29 during implementation.

## Android emulator

Android 14 (API 34), `sdk_gphone64_arm64`. A standalone test Activity wrapped the
production `ContinuousPdfView` with three 600 × 840 pt pages. Commands sent actual
ADB touch input to the emulator. The complete Expo bridge also compiled in the
repository's Gradle build.

| Input | Observed result |
| --- | --- |
| Book mode, page 0 center, fit scale | Press on page 0 at (300, 420) |
| Right edge, edge turns enabled | Page 1, no press |
| Disable edge turns, tap same edge | Page 1 at (533.3334, 420), scale and page retained |
| Tap outside page | No press |
| Swipe with edge turns disabled | Page 2 |
| Double-tap right edge, edge turns disabled | Zoom 2.5, no press |
| Center tap after zoom | Page 2 at (440, 420) |
| Drag, long press, active ink tool | No press, with successful single taps before and after |
| Enable edge turns again while zoomed | Page 2, zoom 2.5 retained |
| Continuous mode center, fit scale | Page 0 at (300, 420) |
| Continuous page gap | No press |
| Continuous swipe then tap | Page 1 at (300, 636.6666) |
| Continuous double-tap | Zoom 2.5, no press |
| Two distinct taps 125–142 ms apart, fit scale | Both presses on page 0 at (177.77779, 420) and (422.22223, 420) |

The final full `npm run test:kotlin` run passed 124 JUnit tests, including a
regression for distinct rapid taps. A second emulator run on the review fixes
confirmed both rapid tap events, edge double-tap zoom and a positive zoomed
center tap. Pinch injection and end-to-end testing of the Expo example's JS
callback on Android remain outstanding. Touch decisions were tested through
the production Android view.

## iOS simulator

The iPhone 13 mini simulator (iOS 26.4) completed the full XCTest suite with
155 of 155 tests passing after the review fixes for delayed tap targets. The
last edge-boundary fix passed all 51 targeted book and page press tests,
including the new boundary-crossing regression. New view-level tests cover
page coordinates, edge turns, swipes, annotation tools,
double taps, link regions, cropped/rotated/zoomed pages, navigation during the
double-tap interval, source replacement and recognizer reset.

Real Maestro touches on the integrated Expo example produced these results (the
example readout uses one-based page numbers). The final reviewed build passed
the full Maestro smoke flow, including the short drag and tool checks.

| Input | Observed result |
| --- | --- |
| Continuous double-tap | Zoom, no press |
| Continuous single tap | Page 1 at (296.7, 470.7) |
| Book right edge, edge turns enabled | Page 2, no press |
| Same edge after disabling edge turns | Page 2 at (549.8, 457.4), no turn |
| Swipe with edge turns disabled | Page 3 |
| Double-tap at disabled edge | No press, first zoom from height fit to width fit, then a larger zoom on the next double-tap |
| Long press and short drag | No press |
| Tap with Ink tool selected | No press |
| Switch back to View mode and tap | Press on current page |

A comparison with a center double-tap while edge turns were enabled showed the
same initial PDFKit height-fit to width-fit zoom. The measured color-bar span
changed from 1,075 to 1,085 screen pixels in both cases.

## Web and TypeScript

The full Jest run passed 466 tests across 37 suites, including view-driven
page press, gesture and coordinate tests. The library and example type checks,
format check, workflow lint, library build and example web export passed. Both
Playwright browser rendering tests passed.

Chromium at 390 × 844 CSS pixels exercised the exported example with pointer
input. A continuous tap produced page 1 at (306.0, 478.3). The book edge tap
turned to page 2 without a press. After disabling edge turns, a right-edge tap
reported page 2 at (579.7, 421.0) without turning. A double-click left the press
readout unchanged.

## Integration with precise view positioning (#197)

After merging the latest `main`, the combined Jest suite passed 486 tests across
38 suites. Library and example type checks, formatting and workflow lint checks,
Kotlin lint, and Swift formatting checks for the merged native files passed.

## Physical device checks outstanding

- iPhone and iPad: check single and double taps, swipes, pinches, long presses,
  native PDF links, active tools, finger/Pencil input, and toggling edge turns at
  fit and zoom.
- Android phone and tablet: perform the same touch checks where supported,
  including pinch, and verify the Expo example readout and edge toggle.
- Verify hardware-key page turns in book mode on physical devices.
