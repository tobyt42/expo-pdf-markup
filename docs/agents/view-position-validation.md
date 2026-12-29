# View position validation for issue #197

## Reproduction

Use the example app's **Jump to point** and **Back to position** buttons. The jump saves the current position, then targets visible-page PDF point `(100, 300)` on the second page (the first page for a single-page document), with a 24-point top inset. Back restores the saved position and zoom.

Use the **Scan regression** document to exercise rotated pages and nonzero crop origins. Both modes use the same zero-origin, y-up visible-page coordinates as annotations. Switch **Book mode** on and off, zoom before jumping, and try a jump near the end of the document. The document's boundaries can constrain the landing.

## Automated and emulator evidence, 2026-12-29

- iOS: all 11 view-position XCTest cases passed on iPhone 18 Pro (iOS 27.0) and iPhone 17 Pro (iOS 26.4). Two existing keyboard/area-markup regression cases also passed on iOS 26.4 (13 tests total). The XCTest cases cover both modes, current-page and inset navigation, zoom preservation, horizontal pan, end constraints, rotated/cropped pages, JSON restoration, resize/mode change, missing page/document, and animation interruption. Swift formatting and lint passed for the changed files.
- Android: `:tobyt-expo-pdf-markup:testDebugUnitTest :app:assembleDebug` succeeded with 123 passing JVM tests, including seven position-layout tests. Kotlin formatting and lint passed.
- Android emulator: a temporary React Native host using the actual public ref on `emulator-5554` (Android 14, arm64-v8a) passed 57 navigation checks. These exercised both modes, current-page moves, inset, end clamping, zoom preservation, JSON round trips, rotated and cropped pages at 0/90/180/270 degrees, missing page and missing document, and page events. Animated moves completed or returned false on interruption by a new call, `getPosition`, or a changed `page` prop. ADB input confirmed touch and hardware page-turn interruptions and the existing JS text-entry callback successfully created a free-text annotation.
- TypeScript: typechecks, Prettier, ESLint and workflow lint passed; Jest passed 472 tests in 38 suites (95 platform skips).
- Web: the Jest DOM suite includes position moves, layout constraints, zoom and JSON round trips, rotation/crop dimensions, cancellation, animated non-adjacent fit-book slides, reduced motion, resize and mode change. The native wrapper bridge test checks ref forwarding and compatibility with `onTextInputRequested`.

The local integration worktree retains the Android probe, log, Gradle output and screenshots in `build/test-results/android-position-197/`. The iOS result bundles and logs, including inset screenshots, are in `build/test-results/ios-position-197/` (`position-fit-ios26` and `position-fit-ios27`). These are generated test artifacts.

The local full iOS 27.0 suite was interrupted after five existing keyboard-related test cases failed and `InkSharpnessTests.testInkStillShowsInAPDFViewWithoutTheInkOverlay` hung. A targeted rerun of the five cases passed on the base commit. An ordered rerun of the preceding annotation-coordinate, model, serialization, area-markup and book-mode suites passed 98/98 on the base commit and 109/109 on the final branch including all 11 position cases. The earlier keyboard failures did not recur. The logs and bundles are retained as `position-baseline-ios27`, `position-baseline-prefix-ios27`, and `position-final-prefix-ios27`. The full hosted iOS XCTest job remains to be verified.

## Outstanding physical-device checks

- On iPhone and iPad, pinch zoom and pan in both modes, save a position, jump, then restore it. Repeat with rotation, split-view resize where supported, and the rotated/cropped sample.
- On physical Android phones/tablets, repeat those moves and check gesture interruption during an animated move, including a hardware page-turner.
- With OS reduced motion enabled on each native platform, verify an animated request lands immediately. Check the same setting through the browser on a device with touch input.
- Confirm page events, annotation gestures and the text dialog continue to behave as expected after precise navigation.
