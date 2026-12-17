---
'@tobyt/expo-pdf-markup': patch
---

On iOS 16 and later, ink now stays sharp when you zoom in, whether it was loaded from an annotation set or drawn in ink mode (at the fitted zoom or while zoomed in). Before, on devices, it could stay at the resolution of the fitted zoom and look blocky while the page itself was sharp. Ink now draws above highlights, stamps and text on the page. The annotation format is unchanged. This is a Swift change: rebuild the native app (for example `npx expo run:ios` or a new development build) to get it.
