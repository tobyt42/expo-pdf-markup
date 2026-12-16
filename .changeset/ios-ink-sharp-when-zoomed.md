---
'@tobyt/expo-pdf-markup': patch
---

On iOS 16 and later, ink loaded from an annotation set now stays sharp when you zoom in. Before, on devices, it could stay at the resolution of the fitted zoom and look blocky while the page itself was sharp. The annotation format is unchanged. This is a Swift change: rebuild the native app (for example `npx expo run:ios` or a new development build) to get it.
