---
'@tobyt/expo-pdf-markup': patch
---

On iOS 16 and later, ink now stays sharp when you zoom in, whether it was loaded from an annotation set or drawn in ink mode. Before, it could stay at the resolution of the fitted zoom and look blocky while the page itself was sharp. Ink now draws above highlights, stamps and text on the page. The annotation format is unchanged. Ink already saved inside the PDF file still looks blocky when zoomed in (tobyt42/expo-pdf-markup#188).
