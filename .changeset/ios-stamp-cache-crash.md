---
'@tobyt/expo-pdf-markup': patch
---

On iOS, documents with stamps no longer crash the app now and then while PDFKit draws pages in the background (for example while it recognizes text on a page you scroll to). This is a Swift change: rebuild the native app (for example `npx expo run:ios` or a new development build) to get it.
