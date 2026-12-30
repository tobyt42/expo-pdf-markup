# @tobyt/expo-pdf-markup

[![npm version](https://img.shields.io/npm/v/@tobyt/expo-pdf-markup.svg)](https://www.npmjs.com/package/@tobyt/expo-pdf-markup)
[![npm downloads](https://img.shields.io/npm/dw/@tobyt/expo-pdf-markup.svg)](https://www.npmjs.com/package/@tobyt/expo-pdf-markup)
[![license](https://img.shields.io/npm/l/@tobyt/expo-pdf-markup.svg)](https://github.com/tobyt42/expo-pdf-markup/blob/main/LICENSE)
[![TypeScript](https://img.shields.io/badge/TypeScript-strict-blue.svg)](https://www.typescriptlang.org/)

An Expo module for displaying and annotating PDFs, with support for iOS, Android, and Web.

**[📖 API Reference](https://tobyt42.github.io/expo-pdf-markup/api/)** · **[🚀 Example App](https://tobyt42.github.io/expo-pdf-markup/example/)**

## Platform support

| Platform | PDF rendering | Annotations |
| -------- | ------------- | ----------- |
| iOS      | ✅            | ✅          |
| Android  | ✅            | ✅          |
| Web      | ✅            | ✅          |

## Installation

```sh
npm install @tobyt/expo-pdf-markup
```

### iOS

```sh
npx pod-install
```

### Web

Web rendering uses [pdfjs-dist](https://github.com/mozilla/pdfjs-dist). Install it as a dependency:

```sh
npm install pdfjs-dist
```

Then add the Metro config plugin to your `metro.config.js`:

```js
const { getDefaultConfig } = require('expo/metro-config');
const { withPdfMarkup } = require('@tobyt/expo-pdf-markup/metro');

const config = getDefaultConfig(__dirname);
module.exports = withPdfMarkup(config);
```

`withPdfMarkup` does three things automatically:

1. **Patches `import.meta`** in pdfjs-dist so Metro can bundle it (pdfjs-dist uses ESM syntax in a Node.js-only code path that is otherwise unreachable in a browser).
2. **Copies the pdfjs worker** to `public/pdf.worker.min.mjs` in your project root so it is served alongside your app (same-origin, no CORS issues). The default worker URL is `./pdf.worker.min.mjs` (relative to the page), so it works whether your app is hosted at the root or a sub-path.
3. **Copies the pdfjs WebAssembly files** to `public/wasm/` in your project root. pdfjs-dist v6 decodes some image data (JBIG2/CCITT fax, JPEG2000, ICC colour) in WebAssembly and fetches these files at runtime; without them such content — scanned pages, some music notation — renders blank. The default WASM URL is `./wasm/` (relative to the page).

Both are regenerated on each Metro start if missing, so you can add them to `.gitignore`:

```
public/pdf.worker.min.mjs
public/wasm/
```

#### Using a different worker or WASM URL

If you are not using Metro (e.g. Webpack or a custom CDN), set the URLs before mounting the view:

```ts
import { setPdfJsWorkerSrc, setPdfJsWasmUrl } from '@tobyt/expo-pdf-markup';

setPdfJsWorkerSrc('https://your-cdn.example.com/pdf.worker.min.mjs');
setPdfJsWasmUrl('https://your-cdn.example.com/wasm/');
```

#### Asset loading on web

`expo-asset` returns a full URL on web (`https://…` or `http://…`), not a local path. Pass it directly to `source` — pdfjs accepts URLs:

```ts
// asset.localUri on web is already a URL; the .replace() is a no-op
setPdfPath(asset.localUri.replace('file://', ''));
```

## Usage

Full API reference is available at **[tobyt42.github.io/expo-pdf-markup](https://tobyt42.github.io/expo-pdf-markup/api/types/ExpoPdfMarkupViewProps.html)**.

```tsx
import { ExpoPdfMarkupView } from '@tobyt/expo-pdf-markup';
import type { AnnotationMode } from '@tobyt/expo-pdf-markup';
import { Asset } from 'expo-asset';
import { useEffect, useState } from 'react';
import { StyleSheet } from 'react-native';

export default function App() {
  const [pdfPath, setPdfPath] = useState<string | null>(null);
  const [annotations, setAnnotations] = useState(JSON.stringify({ version: 1, annotations: [] }));

  useEffect(() => {
    async function preparePdf() {
      const asset = Asset.fromModule(require('./assets/document.pdf'));
      await asset.downloadAsync();
      if (asset.localUri) setPdfPath(asset.localUri.replace('file://', ''));
    }
    preparePdf();
  }, []);

  if (!pdfPath) return null;

  return (
    <ExpoPdfMarkupView
      source={pdfPath}
      style={StyleSheet.absoluteFill}
      annotationMode="ink"
      annotationColor="#FF0000"
      annotationLineWidth={3}
      annotations={annotations}
      onLoadComplete={({ nativeEvent: { pageCount } }) => console.log(`Loaded ${pageCount} pages`)}
      onPageChanged={({ nativeEvent: { page, pageCount, pageWidth, pageHeight } }) =>
        console.log(`Page ${page + 1} of ${pageCount} (${pageWidth}×${pageHeight}pt)`)
      }
      onAnnotationsChanged={({ nativeEvent }) => setAnnotations(nativeEvent.annotations)}
      onError={({ nativeEvent: { message } }) => console.error(message)}
    />
  );
}
```

### Dark pages

Set `darkPages={true}` to display light content on dark grey paper (`#181818`). The colours
inside the PDF, including embedded annotations and images, are inverted with reduced contrast.
Their hue changes (for example blue becomes orange). Editable and read-only annotations and
markers retain their hue and are lightened where necessary. Highlights remain translucent,
and the annotation colours returned to the host app and the PDF file itself stay unchanged.
The host app controls `backgroundColor` separately and can toggle `darkPages` while reading
without changing the page, position or zoom. The default is `false`. Dark pages work on Android,
web and iOS 16 or later. On iOS 15 the document remains light. Android uses the system
`PdfRenderer`, which can omit embedded annotations (observed with embedded ink on Android 14)
in both light and dark mode.

To show matching swatches in an annotation colour picker, use the exported function:

```tsx
import { darkPageAnnotationColor } from '@tobyt/expo-pdf-markup';

const displayedColor = darkPages ? darkPageAnnotationColor('#4A126A') : '#4A126A';
```

The function accepts hex colours with 3, 4, 6 or 8 digits (alpha last), returns full-length
upper-case hex, and leaves other strings unchanged. Keep using the original colour when
setting `annotationColor` or storing annotations.

### Navigate to an exact point and save a position

On iOS, Android and web, attach an `ExpoPdfMarkupViewRef` to navigate within a page in
continuous or book mode. Pages are zero-based and points use the same visible-page PDF
coordinates as annotations (origin at the bottom-left, y increasing upwards, after crop and
rotation). `topInset` is measured in view points from the top of the view.

```tsx
import { ExpoPdfMarkupView } from '@tobyt/expo-pdf-markup';
import type { ExpoPdfMarkupViewRef, ViewPosition } from '@tobyt/expo-pdf-markup';
import { useRef } from 'react';
import { Button, View } from 'react-native';

function Reader({ pdfPath }: { pdfPath: string }) {
  const pdfRef = useRef<ExpoPdfMarkupViewRef>(null);
  const previous = useRef<ViewPosition | null>(null);

  async function jump() {
    previous.current = (await pdfRef.current?.getPosition()) ?? null;
    await pdfRef.current?.showPoint({ page: 2, point: { x: 100, y: 400 }, topInset: 24 });
  }

  async function goBack() {
    if (previous.current) {
      // The position can also be stored and restored in a later session.
      const stored = JSON.stringify(previous.current);
      await pdfRef.current?.restorePosition(JSON.parse(stored));
    }
  }

  return (
    <View style={{ flex: 1 }}>
      <ExpoPdfMarkupView ref={pdfRef} source={pdfPath} style={{ flex: 1 }} />
      <Button title="Jump to point" onPress={jump} />
      <Button title="Back" onPress={goBack} />
    </View>
  );
}
```

`showPoint` keeps the current zoom and brings the point into view, constrained by the document
edges. It scrolls sideways only when needed. `getPosition` returns the page, the point at the
view's top-left (which may lie in a margin), and the relative zoom. A zoom of `1` means the
initial fitted size for the current display mode. `restorePosition` returns to that position and
zoom as closely as possible after a resize, rotation or display mode change.

Both moving methods accept `animated: true` (`restorePosition` takes this in its optional second
argument). Animation defaults to off and respects reduced motion. The methods resolve `true`
when the move finishes or `false` when the document or page is unavailable or the move is
interrupted. `getPosition` resolves `null` when no document is loaded.

`onPageChanged` continues firing as the visible page changes. Avoid copying its page back into
the `page` prop when using precise navigation. Changing `page` on Android and web scrolls to the
page's top, which can undo the precise landing.

### Custom text input UI

If you provide `onTextInputRequested`, the built-in native prompt is skipped and your callback is
used instead. The callback receives a request object with `mode`, `page`, `point`, and
`currentText` for edit flows, so you can prefill your own UI when the user taps an existing text
annotation while the text tool is active.

### Read-only annotation layer

Pass a second serialised annotation set to `readOnlyAnnotations` to show marks beneath the
editable set, for example when displaying another reader's annotations. Both sets use the same
`AnnotationsData` format and page coordinates. `readOnlyAnnotationsOpacity` defaults to `1` and
multiplies each mark's transparency, including highlights and emoji stamps.

```tsx
<ExpoPdfMarkupView
  source={pdfPath}
  annotations={annotations}
  readOnlyAnnotations={otherAnnotations}
  readOnlyAnnotationsOpacity={0.4}
  onAnnotationsChanged={({ nativeEvent }) => setAnnotations(nativeEvent.annotations)}
/>
```

All editing tools operate exclusively on `annotations`, and `onAnnotationsChanged` returns
only that set. IDs may be shared between layers. Duplicate IDs within the read-only set are
drawn independently. Both props can change while the document is open, including swapping the
two sets in one render. Pass `undefined` or an empty string to clear the read-only layer;
unreadable JSON also clears it. These props work on iOS, Android and web in both display modes.

The example app includes a sample read-only layer, a layer swap button and an opacity toggle.

### Page taps and book navigation

Use `onPagePress` to receive a single tap on a PDF page on iOS, Android or web,
in continuous or book mode. The event is delivered in view-only mode (`annotationMode="none"`).
It contains the zero-based page index and a point in [visible-page coordinates](docs/annotation-coordinates.md),
with the origin at the bottom-left and units in PDF points.

```tsx
<ExpoPdfMarkupView
  source={pdfPath}
  displayMode="book"
  edgeTapsTurnPages={false}
  onPagePress={({ nativeEvent: { page, point } }) => {
    console.log(page, point.x, point.y);
  }}
/>
```

Page-turn taps, double-taps, drags, swipes, pinches, long presses, taps outside a page,
active annotation tools, marker presses and taps that follow supported PDF links do not emit
`onPagePress`.
Single-tap delivery may wait for the platform's double-tap interval.

`edgeTapsTurnPages` defaults to `true` and applies only in book mode. Set it to `false`
to allow ordinary page taps at the edges and double-tap zoom there where supported.
Swipes and hardware keys still turn pages. You can toggle the prop while a document is open
without moving the view. Host apps on iOS and Android need a native rebuild to use these props.

## Markers

Markers are host-controlled signs drawn above both read-only and editable annotations. They use
visible-page PDF coordinates, with `point` at the centre of the circle. Markers stay upright on
rotated pages and scale as the page zooms. Pass a serialised `MarkersData` value as `markers`.

```tsx
const markerData: MarkersData = {
  version: 1,
  markers: [
    {
      id: 'jump', page: 0, point: { x: 100, y: 300 }, color: '#215E9E',
      icon: 'arrow-forward', label: 'Next section', pressable: true, movable: true,
      accessibilityLabel: 'Go to next section',
    },
  ],
};

<ExpoPdfMarkupView
  ref={pdfRef}
  source={pdfPath}
  markers={JSON.stringify(markerData)}
  onMarkerPress={({ nativeEvent: { id } }) => console.log(id)}
  onMarkerMoved={({ nativeEvent: { id, page, point } }) => {
    // Update the host app's marker data with the new position.
    console.log(id, page, point);
  }}
/>
```

Each marker requires `id`, `page`, `point`, and `color`. The optional `variant` is `'filled'`
(default) or `'outlined'`, and `size` is the diameter in PDF points (default 28). Choose an
`icon` (`'arrow-back'`, `'arrow-forward'` or `'flag'`) or `text` of up to three characters.
An unrecognised icon falls back to text. `label` displays beside the marker, `opacity` defaults
to 1, and `selected` adds a ring. `pressable` and `movable` both default to false.

A pressable marker or its label has a touch area of at least 44 by 44 view points at any zoom.
Overlapping hit areas choose the closest marker. Presses take priority over book edge turns,
double-tap zoom, page presses, embedded links and annotation tools. Dragging a movable marker
keeps it within its page and emits one move event on release. A cancelled drag restores its
previous position. Inert markers allow touches through, and markers are excluded from annotation
editing and the annotation change events. To remove markers with an eraser, handle presses and
update your marker data while the eraser is active.

Marker updates apply while the document is open without moving the view. Empty or unreadable
JSON clears the layer, invalid entries and pages outside the document are skipped, and duplicate
IDs use the last valid entry. The dropped position stays until the next marker data update.

Supply `accessibilityLabel` for every pressable marker. It is exposed as an accessible button,
including keyboard activation on web. Labelled inert markers are also accessible. Call
`await pdfRef.current?.pulseMarker(id)` to highlight a marker for about a second, respecting
reduced motion. Combine `showPoint`, `getPosition` and `restorePosition` to build links and a way
back in your host app. A native rebuild is required on iOS and Android.

## Development

This module uses the [Expo Modules API](https://docs.expo.dev/modules/overview/). The `example` directory contains a test app.

The library development environment and example use Expo SDK 58, React 19.3, and React Native
0.88. Use Node.js 22.13+ or 24.3+ (even-numbered releases). Install dependencies with `npm ci`
in both the root and `example` directories.

Builds and type checks use TypeScript directly. ESLint uses the public Expo flat config,
and Jest uses `jest-expo` presets for iOS, Android, Web, and Node. Test types are checked
separately with `npm run typecheck:tests`, since Jest uses Babel to transform TypeScript.
React and React DOM are pinned together for the web tests.

`expo-doctor` in `example` reports duplicate copies of native dependencies from the separate
root and example installs, including the library's peer dependencies. Their versions match;
the native builds select the example's copies. Keep both installations aligned when upgrading.

```sh
# Build the module
npm run build

# Run the example app
cd example
npx expo start
```

## Core Team

<table>
  <tr>
    <td align="center"><a href="https://github.com/tobyt42"><img src="https://avatars.githubusercontent.com/u/1678364?v=4" width="100px;" alt=""/><br /><sub><b>Toby Terhoeven</b></sub></a><br /></td>
  </tr>
</table>

## Used by

- [Choir](https://www.thechoirapp.com) — a choir practice app for iOS, Android and Web

## License

MIT

### Annotation coordinates and compatibility

Annotations use zero-origin visible-page coordinates, in PDF points with y increasing upward.
See [the coordinate contract and upgrade guidance](docs/annotation-coordinates.md) for cropped
and rotated pages, v1 compatibility limits, and native rebuild requirements.

### Reading annotation JSON

Ink points in an annotation set may be stored in object form (`{"x": 40, "y": 100}`) or array
form (`[40, 100]`), and one ink stroke may mix both. Use `parseAnnotations` to read raw
annotation JSON in your own code: it accepts either form and always returns ink points as
`{ x, y }` objects, so the `AnnotationPoint` and `InkAnnotation` types are unchanged.

```tsx
import { parseAnnotations, type InkAnnotation } from '@tobyt/expo-pdf-markup';

const { annotations } = parseAnnotations(storedJson);
const inks = annotations.filter((a): a is InkAnnotation => a.type === 'ink');
```

Malformed ink points are skipped. `parseAnnotations` throws if the JSON can't be parsed or has
no `annotations` array, so lost data isn't mistaken for an empty set. It doesn't round values.
`AnnotationPointArray` (`[number, number]`) types raw array-form ink points.

### Writing ink points in array form (`inkPointFormat`)

Whenever an annotation set is written, each ink coordinate is rounded to 0.1 pt and consecutive
duplicate ink points are dropped. By default ink points are still written in object form, which
every release can read. Set `inkPointFormat="array"` to write them in the shorter array form
instead; the clean-up is the same, the output is identical on iOS, Android and web, and
`version` stays at 1.

```tsx
<ExpoPdfMarkupView
  source={pdfPath}
  annotations={annotations}
  inkPointFormat="array"
  onAnnotationsChanged={({ nativeEvent }) => setAnnotations(nativeEvent.annotations)}
/>
```

**Rollout rule:** only choose `'array'` once every version of your app that might read the
annotation set includes the release of this library with the array-form readers. Earlier
releases can't read array form: iOS rejects the whole annotation set, Android throws and web
draws `NaN`. So ship a version of your app with this release first,
and switch to `'array'` once that is the oldest version still in use.

Changing `inkPointFormat` writes nothing and doesn't fire `onAnnotationsChanged`. It applies from
the next edit, when the whole annotation set is written in the chosen form, whichever form it was
loaded in. Loading an annotation set never rewrites it.

### Highlighting and underlining on iOS

With `annotationMode="highlight"` or `"underline"`, drag one finger to mark a rectangular area on
any page, including scanned PDFs. Highlights cover the rectangle; underlines follow its lower
edge. The tools use area selection on text-bearing pages too, without snapping to text lines.

The active tool captures touch input so marking does not scroll the page. Set
`annotationMode="none"` to scroll, pinch to zoom, or turn pages by touch, then reselect the tool.
The `page` prop and book-mode hardware keys remain available while marking; navigating cancels
an unfinished drag. Cancelling a gesture or switching tools also discards the unfinished area.
These Swift changes require a native iOS rebuild; a JavaScript-only update cannot install them.
