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

### Custom text input UI

If you provide `onTextInputRequested`, the built-in native prompt is skipped and your callback is
used instead. The callback receives a request object with `mode`, `page`, `point`, and
`currentText` for edit flows, so you can prefill your own UI when the user taps an existing text
annotation while the text tool is active.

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
active annotation tools and taps that follow supported PDF links do not emit `onPagePress`.
Single-tap delivery may wait for the platform's double-tap interval.

`edgeTapsTurnPages` defaults to `true` and applies only in book mode. Set it to `false`
to allow ordinary page taps at the edges and double-tap zoom there where supported.
Swipes and hardware keys still turn pages. You can toggle the prop while a document is open
without moving the view. Host apps on iOS and Android need a native rebuild to use these props.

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
