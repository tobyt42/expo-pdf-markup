---
'@tobyt/expo-pdf-markup': minor
---

Respond to taps on a PDF page with the new `onPagePress` callback, for example to show or hide your toolbar. It fires for single taps when `annotationMode` is `"none"`, and gives you the zero-based page index and the tapped point in visible-page PDF coordinates.

In book mode, taps near the left and right edges still turn pages by default. Set the new `edgeTapsTurnPages` prop to `false` to receive those taps through `onPagePress` instead; swipes and hardware keys still turn pages.
