# @tobyt/expo-pdf-markup

## 2.3.0

### Minor Changes

- 7e8238b: Add dark page display with the `darkPages` prop on iOS 16+, Android and web. Annotations and markers remain readable, and the exported `darkPageAnnotationColor` helper lets apps match their colour pickers.

## 2.2.0

### Minor Changes

- 6d76295: Place your own markers on PDF pages, for example to build links between pages or movable flags.

  - Pass serialised `MarkersData` to the new `markers` prop. Each marker has a colour and can have an icon or short text, a label and an `accessibilityLabel`.
  - Set `pressable` or `movable` on a marker, then handle `onMarkerPress` and `onMarkerMoved`.
  - Call `pulseMarker(id)` on the view ref to highlight a marker for about a second.

  Markers are drawn above annotations and are kept separate from them, so they are never included in `onAnnotationsChanged`.

- a14a9aa: Respond to taps on a PDF page with the new `onPagePress` callback, for example to show or hide your toolbar. It fires for single taps when `annotationMode` is `"none"`, and gives you the zero-based page index and the tapped point in visible-page PDF coordinates.

  In book mode, taps near the left and right edges still turn pages by default. Set the new `edgeTapsTurnPages` prop to `false` to receive those taps through `onPagePress` instead; swipes and hardware keys still turn pages.

- 1d0f4bb: Jump to an exact point in a PDF, and save the reader's position to restore later. `ExpoPdfMarkupView` now accepts a `ref` (`ExpoPdfMarkupViewRef`) with these methods, in both continuous and book mode:

  - `showPoint({ page, point })` brings a point on a page into view and keeps the current zoom.
  - `getPosition()` returns the current page, point and relative zoom as a `ViewPosition`, which you can store as JSON.
  - `restorePosition(position)` returns to a saved position and zoom as closely as the layout allows.

  If you use these methods, avoid copying the page from `onPageChanged` back into the `page` prop: on Android and web this scrolls to the top of the page and can undo the move.

- 4878224: Show a second set of annotations that can't be edited, for example another reader's notes, beneath the user's own. Pass it to the new `readOnlyAnnotations` prop in the same format as `annotations`, and use `readOnlyAnnotationsOpacity` (0 to 1, default 1) to fade it.

  The editing tools and `onAnnotationsChanged` only ever affect the editable `annotations` set. You can change both new props while a document is open.

## 2.1.1

### Patch Changes

- 1282db8: The published package is smaller: it no longer includes the iOS XCTest sources (`ios/Tests/`).
- 9164a66: On iOS 16 and later, ink now stays sharp when you zoom in, whether it was loaded from an annotation set or drawn in ink mode. Before, it could stay at the resolution of the fitted zoom and look blocky while the page itself was sharp. Ink now draws above highlights, stamps and text on the page. The annotation format is unchanged. Ink already saved inside the PDF file still looks blocky when zoomed in (tobyt42/expo-pdf-markup#188).
- 48a4a6f: On iOS, documents with stamps no longer crash the app now and then while PDFKit draws pages in the background (for example while it recognises text on a page you scroll to).

## 2.1.0

### Minor Changes

- 9ea74e1: Smaller, more portable ink in annotation sets, on iOS, Android and web.

  - **Reading:** every platform now reads ink points in object form (`{"x": …, "y": …}`), array form (`[x, y]`) or a mix of both within one ink stroke. A malformed ink point, or an ink stroke that isn't an array, is skipped and the rest of the annotation set still loads (previously iOS and Android could reject the whole set, and web could draw `NaN`).
  - **Writing:** ink coordinates are now rounded to the nearest 0.1 pt (at most one decimal digit, whole numbers without `.0`) and consecutive duplicate ink points within an ink stroke are dropped; a stroke that collapses to a single point is kept as two identical points so it still draws as a dot. This clean-up happens only when an annotation set is written, identically on every platform: ink points keep full precision while drawing and moving, and bounds and all other fields are written exactly as before. Ink points are still written in object form by default, but the coordinate values written will differ slightly from earlier releases. Loading an annotation set writes nothing and doesn't fire `onAnnotationsChanged`.
  - **New `inkPointFormat` prop:** `'object'` (the default) or `'array'`, which makes ink-heavy annotation sets noticeably smaller; `version` stays at 1. Changing the prop doesn't write anything or fire `onAnnotationsChanged`; it applies from the next edit, when any annotation set loaded in either form is written in the chosen form. Only choose `'array'` once every version of your app that might read the annotation set includes this release or a later one, because earlier releases can't read array form.
  - **New exports:** a platform-neutral `parseAnnotations(json)` helper, which reads either form and always returns ink points in object form (throwing on JSON that can't be parsed or has no `annotations` array), and the `AnnotationPointArray` and `InkPointFormat` types. `AnnotationPoint` and `InkAnnotation` are unchanged.

### Patch Changes

- bcb86ff: Tested with Expo SDK 58 and React Native 0.88.

## 2.0.0

### Major Changes

- 08d6547: Fix iOS annotation placement, moving and erasing on cropped or rotated PDFs, including stamps in thumbnails and text after reopening.

  iOS annotation coordinates and `onTextInputRequested.point` now use the visible page, with `(0, 0)` at its bottom-left after rotation. Some annotations saved by older iOS versions may move; existing data is not automatically migrated. Back up saved annotations before upgrading.

  Rebuild your native iOS app to apply these fixes.

- c9f8824: On iOS, drag a rectangle to highlight or underline any page, including scans. This replaces text-selection highlighting and underlining; marks no longer snap to text lines.

  Switch `annotationMode` to `"none"` to scroll, zoom or turn pages by touch. Programmatic page changes and book-mode keyboard controls still work while marking.

  Rebuild your native iOS app to use this behaviour.

## 1.2.0

### Minor Changes

- 055cf02: Add book mode. `ExpoPdfMarkupView` takes a new `displayMode` prop, `'continuous'` (the default) or `'book'`. Book mode shows one page at a time, fitted to the view, and turns pages sideways with a slide animation: swipe horizontally, tap the outer quarter of the view on either side, or press the arrow or Page Up / Page Down keys, which is what Bluetooth page-turner pedals send. Pinch to zoom still works, and while the page is zoomed in a swipe pans instead of turning. Markup tools keep working in book mode and take priority over swipes and taps, while hardware keys still turn the page. `page` and `onPageChanged` behave the same in both modes, and changing `displayMode` or rotating keeps the current page. Leaving `displayMode` out keeps today's continuous behaviour. The library adds no user-facing text: page indicators and announcements are up to your app. Book mode needs a new native build.

## 1.1.4

### Patch Changes

- 63fdb1c: Always serialise `paths` on ink annotations, even when the platform returns no stroke geometry. The `Annotation` type declares `paths` as non-optional, but iOS and Android both omitted the key when geometry was missing, so consumers dereferencing `annotation.paths` crashed with a `TypeError` instead of seeing an empty stroke list.
- 2463b24: Fix `withPdfMarkup` leaving a stale pdfjs worker in `public/` after a pdfjs-dist upgrade. The Metro plugin copied `pdf.worker.min.mjs` and the `wasm/` assets only when they were absent, so once a project had them the copies were pinned to whichever pdfjs-dist version was installed first. Upgrading pdfjs-dist then broke web rendering with `The API version "x" does not match the Worker version "y"`, and silently stale wasm assets could mis-decode JBIG2/CCITT fax, JPEG2000 and ICC colour data. The plugin now compares each file against the installed pdfjs-dist and re-copies whenever it differs, so upgrades and downgrades both self-correct while unchanged files stay a no-op on Metro restart.
- 3aeeae8: Revert the iOS 27 beta workaround for the PDFKit ink annotation regression. Ink annotations use PDFKit's built-in ink storage again now that `PDFAnnotation.add(_:)`/`.paths` behaves correctly, restoring the standard rendering and serialisation behaviour.

## 1.1.3

### Patch Changes

- 5bb3360: Work around an iOS 27 beta PDFKit regression where `PDFAnnotation.add(_:)`/`.paths` silently drops ink annotation stroke geometry. Ink annotations now store and render their own stroke data instead of relying on PDFKit's built-in ink storage, so drawing, persisting, erasing and moving ink markup continues to behave correctly on iOS 27.

## 1.1.2

### Patch Changes

- 2970fc6: Support pdfjs-dist v6 on the web renderer. Adapt to the v6 API changes: `getDocument` now takes a parameters object (`{ url }`) rather than a bare string, and `PDFDocumentProxy.destroy()` was removed in favour of `loadingTask.destroy()`. Pass `canvas: null` to `page.render()` so pdfjs keeps rendering into our own 2D context (the v6 types made `canvas` required) without taking ownership of the canvas element.

  pdfjs-dist v6 also moved image decoding (JBIG2/CCITT fax, JPEG2000, ICC colour) into WebAssembly, which is fetched at runtime from a configurable `wasmUrl`. Without it, affected image data — scanned pages and some music notation — renders blank. `withPdfMarkup` now copies the WASM files to `public/wasm/`, the view sets `wasmUrl` to `./wasm/` by default, and a new `setPdfJsWasmUrl()` export lets consumers point it elsewhere.

  These calls remain compatible with earlier pdfjs-dist versions, so the optional peer dependency range is unchanged.

- a361c91: Verify compatibility with Expo SDK 57 (React Native 0.86). Fix TypeScript strictness errors surfaced by the updated toolchain (`verbatimModuleSyntax`, `noUncheckedIndexedAccess`) with no behaviour change.

## 1.1.1

### Patch Changes

- 3f4fa8c: Android: fix touch-interception lifecycle in the PDF view. The view previously called `requestDisallowInterceptTouchEvent(true)` on every touch event and never released it, and in-progress gestures were never reset when interrupted. This could leave stale touch state on ancestor views shared with sibling screens (e.g. list rows behind the PDF screen becoming unresponsive to taps after navigating back, especially after locking/unlocking the device), and caused unnecessary gesture-handler contention while scrolling.

  Now the parent intercept hold is requested on `ACTION_DOWN` and released on the final `ACTION_UP`/`ACTION_CANCEL` (held across multi-touch pinch), and all in-progress gestures (ink stroke, highlight/underline drag, annotation move, fling) are cancelled and the hold released when the window loses focus (device lock) or the view detaches. Note: an ink stroke interrupted by a device lock is discarded rather than committed.

## 1.1.0

### Minor Changes

- 24c58b8: Add `stamp` annotations for placing consumer-defined text glyphs (e.g. emoji) onto a PDF. New `StampAnnotation` type, `'stamp'` annotation mode, and `stampText`/`stampSize` props let apps arm a stamp (from their own picker UI) and tap to place it; stamps support move and eraser like other bounds-based annotations. A new `StampDefinition` type is exported as a convenience shape for organizing a custom stamp set. Image-backed stamps were intentionally left out — a stored local file path can go stale (app reinstall, cache eviction) and silently break previously-placed stamps, so this stays text-only for now.

### Patch Changes

- 850b4f9: Routine dependency maintenance: upgrade to the latest Expo SDK 55 patch release. Bumps `expo` (55.0.5 → 55.0.26) and `react-native` (0.83.2 → 0.83.6) in the module, and `expo`, `expo-asset`, `expo-font`, `react-native`, `react`, `react-dom` to their SDK 55.0.26-compatible versions in the example app. No runtime behavior changes.
- 95b8c0d: Routine dependency maintenance: patch/minor bumps for transitive and dev dependencies (`@babel/plugin-transform-modules-systemjs`, `@xmldom/xmldom`, `lodash`, `node-forge`, `flatted`, `picomatch`, `yaml`, `brace-expansion`, `shell-quote`, `markdown-it`, `linkify-it`, `form-data`, `hasown`, `ws`), example app `react`/`react-dom`/`@types/react`, and CI Actions (`checkout`, `setup-node`, `upload-pages-artifact`, `deploy-pages`). No runtime behavior changes.

## 1.0.1

### Patch Changes

- 16e0e87: Fix iOS ink strokes missing their first contact point

  Replaces `UIPanGestureRecognizer` with direct `touchesBegan/Moved/Ended` handling for ink drawing. The pan gesture had a minimum-distance threshold that silently dropped the start of every stroke — most noticeable with third-party styluses (e.g. Metapen) where initial contact is slow and deliberate.

  Also disables PDFKit's built-in gesture recognizers while in ink mode, preventing text selection from firing during what was previously the gesture recognition dead zone.

## 1.0.0

### Major Changes

- ea50181: Stable 1.0.0 release — production-ready API for displaying and annotating PDFs on iOS, Android, and Web.

### Patch Changes

- 906ce89: Fix Android blank PDF and scroll position loss when navigating back to a screen containing the PDF view

## 0.6.1

### Patch Changes

- e1a942b: Fix Android custom font rendering

## 0.6.0

### Minor Changes

- fc961ab: Add support for a custom font for text markups
- 26bdae1: When in Move or Eraser mode, annotations are now surrounded by an outline to indicate the scope of the move/erasure
- 26bdae1: A Move tool was added for drag and drop repositioning of annotations
- 76f9b23: Text annotations can now be edited (breaking change, see example/docs)

### Patch Changes

- dae52fb: Reset currentSource in close
- 8146a57: Add padding to Android freeText annotation bounds to prevent text from being clipped when rendered

## 0.5.0

### Minor Changes

- 049130a: Example app is now deployed to Github Pages
- 049130a: Default pdfjs worker source for web implementation is now relative
- e62d562: Support optionally rendering text input prompt on JavaScript side

## 0.4.0

### Minor Changes

- 519e27b: Update metro config plugin so it works in a monorepo too
- 4898177: The onPageChanged event now returns page width and height.
- 5423941: When using gestures to zoom on Web, only the PDF is zoomed in/out instead of the entire UI.

### Patch Changes

- f15901a: Move spacer in Web implementation so it only appears inbetween pages

## 0.3.1

### Patch Changes

- Fixed an issue on iOS, where after selecting a different colour, the previous colour would still be used for the live stroke.

## 0.3.0

### Minor Changes

- PDF rendering and markup is now also supported on Web.

### Patch Changes

- 4dafaf4: Fixed documentation for the source prop - it only accepts absolute local file paths; remote URLs are not supported. Updated the README usage example to reflect real-world usage (loading a bundled asset via expo-asset) and demonstrate key props like annotationMode, annotationColor, annotationLineWidth, annotations, and the event callbacks.

## 0.2.3

### Patch Changes

- fix: exclude ios/Tests from podspec source_files to prevent XCTest

## 0.2.2

### Patch Changes

- Fix gap at top of first page on iOS by changing pageBreakMargins to apply all margin to the bottom

## 0.2.1

### Patch Changes

- Fix freeText annotation colour round-trip by storing the original hex string as a custom PDF annotation key, preventing loss when PDFKit's fontColor returns nil outside a document context

## 0.2.0

### Minor Changes

- 78be89c: Fix freeText annotation colour lost after serialisation on iOS.

  PDFKit stores freeText annotation colours in `fontColor` (not `annotation.color`, which is always `.clear` for text annotations). The `toModel` serialiser was unconditionally reading `annotation.color`, causing all freeText colours to round-trip as black. The fix reads `fontColor` for `text`/`freeText` annotation types and falls back to `annotation.color` for all others.

## 0.1.0

### Minor Changes

- Initial release.
