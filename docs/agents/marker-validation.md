# Marker validation (#196)

The platform checks below were performed on 2026-12-29 during implementation.

## iOS simulator

The iPhone 13 mini simulator (iOS 26.4) passed the full 182-case XCTest suite,
including marker and existing page press tests. The subsequent targeted run passed
60 tests, including nine marker tests, 42 book tests and nine page press tests.
The marker tests cover minimum hit size, overlap, press priority, invalid data,
annotation isolation, moving, cancellation, page bounds and rendering order on cropped,
rotated and zoomed pages.

Actual Maestro input on the integrated Expo example produced these results.

| Input | Observed result |
| --- | --- |
| Follow links in continuous and book mode, then Back to position | Navigation and position restored |
| Place marker via page press | Marker appeared near right edge at (537.0, 539.5) |
| Tap marker with book edge taps enabled | Page 1 retained |
| Tap beside marker | Turn to page 2 |
| Drag movable marker across page for 500 ms | Marker moved visibly, same page retained |
| Select eraser and tap placed marker | Placed marker removed, original link retained |

Maestro exposed the marker accessibility labels, with a 44-point-high accessibility
frame for the link marker. Full VoiceOver operation remains outstanding.

The initial run on the iPhone 17 Pro Max simulator (iOS 27.0) failed four assertions in
`PagePressTests.testCroppedRotatedAndZoomedPagePressCoordinates`. The same targeted test on
unmodified `main` (`eba71c6`) reproduced all four assertions at line 118. The complete
iOS 26.4 run passed those assertions.

## Android emulator

The full Gradle suite passed 145 JUnit tests. Marker parsing, hit geometry, priority,
page-constrained dragging and cancellation are covered by production logic tests.

Actual touch input on the Android 14 (API 34) emulator exercised the production PDF view.

| Input | Observed result |
| --- | --- |
| Book mode, small 10 pt marker at page edge, tap outside the glyph within its 44 dp target | Marker press |
| Double-tap the marker | Marker presses, no zoom or turn |
| Tap beside edge marker | Page turn |
| Tap label | Marker press |
| Press marker while eraser active | Marker press, no annotation edit |
| Erase and move underlying editable annotation beneath inert marker | Annotation edited, marker retained |
| Swipe starting on a press-only marker | Page turn |
| Drag movable marker past page boundary | Clamped to page y=840, one move event |
| Cancel movable marker drag | No move event, original centre remained pressable |
| Pulse marker then wait 1.1 seconds | Ring changed, then screenshot matched pre-pulse pixels |
| Continuous mode at 2.5× zoom | Marker press and move, pan and zoom retained |
| Cropped PDF rotated 90° (visible size 840 × 600 pt) | Upright marker, press and move |

A screenshot confirmed the marker above editable ink and a read-only highlight.
UIAutomator exposed the two pressable markers as clickable `android.widget.Button`
children in position order, with the supplied labels. The virtual node provider's
`ACTION_CLICK` invoked the marker press callback. TalkBack itself was absent on both
installed emulators, so spoken feedback and TalkBack gesture navigation remain outstanding.

## Web and TypeScript

The integrated TypeScript and Jest checks passed, with 521 tests in 38 suites.
The view tests cover marker drawing order, pressing and overlap, annotation tool
priority and isolation, dragging and cancellation, malformed input, crop/rotation/zoom,
keyboard activation and pulse behavior. The native bridge tests cover the marker props,
events and imperative pulse method.

The library build, example type check and Expo web export passed. All three Playwright
browser tests passed using the installed Chromium headless shell (revision 1260), including
keyboard activation of a marker on the first PDF page, navigation to the second page and
restoring the first page with the example's Back to position control. The local browser
configuration was overridden for this run because the pinned browser revision was absent.

## Review fixes and final automated checks

The review pass added the iOS long-press regression, reserved stationary taps on
movable-only markers for ordinary page and tool behavior on Android and web, and
updated Android virtual accessibility bounds when the viewport changes. It also
reused Android's existing point transform and made iOS duplicate-ID handling linear.

Final platform QA passed with 184 XCTest tests on the iPhone 13 mini iOS 26.4 simulator
(including all ten marker tests), 146 Gradle JUnit tests, and 522 Jest tests in 38 suites.

## Physical device checks outstanding

- iPhone and iPad: touch and Apple Pencil interaction with pressable, movable and inert
  markers under each annotation tool, plus VoiceOver activation and reading order.
- Android phone and tablet: touch, pinch and marker movement at different zoom levels,
  native TalkBack reading order and activation, and reduced-motion behavior.
- Confirm marker sharpness and placement on rotated and cropped pages on both native platforms.
