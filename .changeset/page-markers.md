---
'@tobyt/expo-pdf-markup': minor
---

Place your own markers on PDF pages, for example to build links between pages or movable flags.

- Pass serialised `MarkersData` to the new `markers` prop. Each marker has a colour and can have an icon or short text, a label and an `accessibilityLabel`.
- Set `pressable` or `movable` on a marker, then handle `onMarkerPress` and `onMarkerMoved`.
- Call `pulseMarker(id)` on the view ref to highlight a marker for about a second.

Markers are drawn above annotations and are kept separate from them, so they are never included in `onAnnotationsChanged`.
