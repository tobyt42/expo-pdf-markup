---
'@tobyt/expo-pdf-markup': minor
---

Jump to an exact point in a PDF, and save the reader's position to restore later. `ExpoPdfMarkupView` now accepts a `ref` (`ExpoPdfMarkupViewRef`) with these methods, in both continuous and book mode:

- `showPoint({ page, point })` brings a point on a page into view and keeps the current zoom.
- `getPosition()` returns the current page, point and relative zoom as a `ViewPosition`, which you can store as JSON.
- `restorePosition(position)` returns to a saved position and zoom as closely as the layout allows.

If you use these methods, avoid copying the page from `onPageChanged` back into the `page` prop: on Android and web this scrolls to the top of the page and can undo the move.
