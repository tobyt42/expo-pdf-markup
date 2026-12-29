---
'@tobyt/expo-pdf-markup': minor
---

Show a second set of annotations that can't be edited, for example another reader's notes, beneath the user's own. Pass it to the new `readOnlyAnnotations` prop in the same format as `annotations`, and use `readOnlyAnnotationsOpacity` (0 to 1, default 1) to fade it.

The editing tools and `onAnnotationsChanged` only ever affect the editable `annotations` set. You can change both new props while a document is open.
