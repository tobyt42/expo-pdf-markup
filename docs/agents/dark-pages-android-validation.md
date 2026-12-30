# Android dark pages validation (#208)

## Automated checks

- All 148 Gradle JUnit tests passed. The suite exercises the shared `fixtures/dark-page-colours.json` conversion on Android and verifies the ARGB conversion used by the annotation and marker drawing paths. The original annotation colours and alpha are retained in storage.
- `DarkPagesViewTest` passed on the emulator. It exercises the native `ContinuousPdfView` in continuous and book mode on an Android emulator. It loads a three-page PDF and an existing black annotation, restores a zoomed position on the second page, switches dark pages on, draws a purple stroke using real `MotionEvent`s, and switches back. It checks the stored page and exact scroll/zoom/position, active tool and annotation results. No extra page or annotation change event is raised. A second view retains its independently configured setting. The Expo prop directly sets the rendering flag and does not invoke document loading. The instrumentation test observes the native page and annotation listeners; it does not subscribe to the JS `onLoadComplete` event. Expo’s `ViewEvent` deliveries require a mounted React Native context with a registered module and a callback invoker; the native instrumentation host does not supply these. The module setter delegates only to `pdfView.darkPages`, whose setter invalidates the view. `onLoadComplete` is dispatched inside `loadPdf`, which is not called by either setter.
- To run on a connected emulator from a prepared Android example, use `./gradlew :tobyt-expo-pdf-markup:connectedDebugAndroidTest -PreactNativeArchitectures=arm64-v8a` in `example/android`. Local offline Gradle could not resolve the UTP result-listener plugin for `connectedDebugAndroidTest`, so the test APK was assembled with `:tobyt-expo-pdf-markup:assembleDebugAndroidTest -PreactNativeArchitectures=arm64-v8a`, installed, and run using `adb shell am instrument -w -e class dev.terhoeven.expopdfmarkup.DarkPagesViewTest dev.terhoeven.expopdfmarkup.test/androidx.test.runner.AndroidJUnitRunner`.

- Kotlin formatting and lint passed. TypeScript QA passed with 522 Jest cases and 137 platform skips using a writable npm cache.

### Review regression checks

The full Gradle JUnit suite passed 149 tests after the translucent-area-markup correction,
including the alpha combination for stored highlights and live previews. The rebuilt
`DarkPagesViewTest` instrumentation test passed on API 34. TypeScript QA passed 612 tests.

A complete debug build of the actual Expo example also succeeded and its mounted React Native
view delivered `PDF loaded: 2 pages` and page-change callbacks on the emulator. However, the
emulator's existing system ANR dialog remained the focused window and prevented touch input,
even after dismiss attempts. A temporary actual-app state-switch probe also could not confirm
the post-load React commits while the dialog was focused. The probe was removed. Direct
measurement of `onLoadComplete` across the Android prop switch remains unverified; the native
view/listener instrumentation and the module setter path described above were checked.

## Emulator evidence, 2026-12-30

Android 14 (API 34, arm64-v8a, `emulator-5554`). A temporary instrumentation host rendered the actual native view into 1080 × 1900 bitmaps on the emulator. This supplied evidence even while Android's unrelated system ANR dialogs covered the temporary screenshot Activity. It did not assert pixels. The PNGs and a contact sheet are in `/private/tmp/pdf-206-android-evidence/`.

| Capture | Observation |
| --- | --- |
| `01-book-overlays.png` | Dark paper `#181818`, previously black vector `#E7E7E7`, black annotation `#EDEDED`, purple `#D5A6F0`, light blue unchanged `#A9CDEF`. Purple read-only stroke, text and outline/label retained their hue. The filled RGB-function marker chose black text. Emoji retained their colours. Host background remained `#384C50`. |
| `02-book-light.png` | Same light-page PDF, original annotation and marker colours. |
| `03-book-no-readonly.png` | Highlight remains rectangular and readable over dark paper and black PDF content without a read-only layer. |
| `04-continuous-overlays.png` | Same layers and markers in continuous mode, including the page gap and the next page. |
| `05-rotated-cropped.png` | Rotated and nonzero crop-origin page rendered with the expected visible bounds and recoloured content. |
| `06-image-only.png` | Raster-only PDF page converted along with its image content. |
| `07-score.png`, `08-score-zoomed.png` | The example score at fit and 2× zoom. Notes and staff lines remain readable. |
| `09-zoomed-overlays.png` | The recoloured layers, markers and PDF content during 2× zoom. |

### Embedded PDF annotation limitation

Both the light and dark screenshots of page 1 omit the fixture's embedded black Ink annotation. The existing Android 14 `PdfRenderer` does not rasterise it in either rendering mode; the Android 14 native rendering code passes display or printing flags without `FPDF_ANNOT`. This feature recolours everything the renderer supplies while preserving its prior light-page rendering. Android's public `RenderParams` API adds flags for text and highlight annotations in API 35 (S Extension 13), and stamp and free-text in 36.1 (S Extension 18), but does not expose an Ink annotation flag. Showing all embedded annotation types on the supported Android range requires an additional PDF rendering solution. The embedded black Ink case of #206 remains outstanding on Android. The PDF files are opened read-only and never modified.

- [AOSP PdfRenderer native implementation](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-14.0.0_r1/libs/hwui/jni/pdf/PdfRenderer.cpp#L85-L107)
- [Android RenderParams flags](https://developer.android.com/reference/android/graphics/pdf/RenderParams#getRenderFlags())

## Outstanding maintainer checks

- A real scan on grey or yellowed paper.
- Physical Android devices, including pinch/pan while zoomed.
