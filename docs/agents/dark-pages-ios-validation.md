# Dark pages on iOS (#209)

## Simulator validation

On 2026-12-30, the iPhone 17 Pro Max simulator (iOS 27.0, Xcode 27.2) passed all six
`DarkPagesTests` XCTest cases through `ExpoPdfMarkupView`. The tests use
`InkRenderHarness` to measure rendered pixels at device resolution, including page
content, the page background, ink, text and free text, underline, stamp, unchanged
colour emoji, rectangular highlights, outlined and labelled markers, and the
foreground colour of a filled marker.

| View scenario | Observed result |
| --- | --- |
| Continuous at 2× fitted zoom | White paper becomes `#181818`, black vector content and embedded black ink become `#E7E7E7` within five RGB channel values |
| Switch while Ink is active | Exact scroll offset, current page, relative zoom and tool retained, no load/page/annotation events, source PDF bytes unchanged |
| Existing black and dark purple ink | `#EDEDED` and `#D5A6F0` within five RGB channel values |
| Read-only light ink | `#A9CDEF` retained within five RGB channel values |
| Yellow highlight on the PDF | Rectangular corners with or without read-only marks, at least 3:1 contrast between highlighted paper and content |
| Ink input preview and commit | Lightened pixels, emitted annotation set carries the original colours |
| 90° rotated and cropped image-only page in Book | Correct paper/content shades, outlined and labelled marker backgrounds use paper colour, filled marker text is black, position and events retained on switch |
| Two views | Dark and light paper displayed simultaneously |
| Shared colour fixture | All cases matched the exact uppercase hex conversion, including shorthand, alpha, threshold and half-up rounding |

XCTest records device screenshots as attachments named **Dark page, embedded ink, 2x zoom**,
**Dark annotations and rectangular highlight**, **Dark read-only and editable annotations**,
**Dark text, underline, stamp, read-only text and unchanged emoji**, and
**Dark 90-degree cropped image-only page in book mode, markers**. The iOS validation
workflow uploads the XCTest result bundle.

The full iOS 27.0 run completed 190 tests. It reproduced the four known iOS 27
page-press zoom assertions documented in [marker validation](marker-validation.md)
and one existing marker rendering test's harness zoom assertion. All six dark-page
cases passed. The full iOS 26.4 run on the iPhone 17 Pro Max simulator passed all
190 XCTest tests, including the complete existing suite. A final targeted run
passed all seven dark-page cases after adding a test for returning to previously
displayed pages when the setting changes offscreen.

Actual Maestro touches in the integrated Expo example on iOS 27.0 switched the
supplied score to dark pages, double-tapped to zoom, restored the light page and
switched back to dark while still zoomed. Page 1 of 2 remained selected. Device
screenshots of the score region contained exact `#181818` paper and `#E7E7E7`
content in dark mode, and `#FFFFFF` paper and `#000000` content in light mode.
The entire score region was pixel-for-pixel identical before and after the
light/dark switch cycle at zoom.

TypeScript QA passed with 611 Jest tests in 42 suites, following the integration of
the web implementation and shared fixture. SwiftLint reported warnings and no
serious violations.

The review follow-up passed 27 targeted XCTest tests on iOS 26.4 covering DarkPages,
AreaMarkup and InkSharpness. It adds a device-pixel regression for the source alpha of a
translucent highlight during input and after commit, and for a translucent read-only
underline at half layer opacity. The shared tile reconciliation retains independent paper
and annotation caches.

## Implementation

On iOS 16 and later, the existing PDF page overlay renders the PDF's content and
embedded annotation appearances into independent opaque tiles before recolouring.
Only visible tiles are retained, at the same screen-resolution scale as the existing
ink tiles. Annotation editing invalidates the annotation tiles separately. PDFKit's
original document, page, scroll view and gesture recognizers stay installed when the
prop changes. The iOS 15 setter returns before applying the mode because page overlays
are unavailable there.

## Maintainer checks outstanding

- Physical iPhone and iPad devices, including touch and Pencil, navigating and zooming.
- A real scan on grey or yellowed paper.

## Tile-cache regression from CI

The iOS 26.5 CI run 52851773105 on iPhone 17 Pro failed
`ReadOnlyAnnotationTests.testOpacityFadesAllTypesAndDuplicateIDsAndInvalidJSONClears`.
The original full-opacity and post-clear images were byte-for-byte identical. The restored
highlight coverage was 1.5 times the initial coverage, and the 4× zoom attachment showed
previously cleared text and highlight pixels beneath the new ink stroke. All other tests passed.

The unchanged integration reproduced all ten assertions on the iPhone 17 Pro simulator on
iOS 26.4, three times in a row. The first run reproduced the CI pixel values exactly. The new
shared reconciliation helper had committed its Core Animation transaction before the updated
cache was assigned to the overlay, allowing reentrant viewport/layout updates to attach tiles
that were then dropped from the cache. Paper and annotation tile caches now own their layer
entries before attachment/removal, and the enclosing transaction commits once both caches
are up to date. The existing pixel test also verifies that the attached light-page tile layers
match the cache entries after every opacity and content change and after zoom.

With the corrected cache, all three iterations of the strengthened test passed on the same
local simulator. TypeScript QA passed all 612 Jest cases.
