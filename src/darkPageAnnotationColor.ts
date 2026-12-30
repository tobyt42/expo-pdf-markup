export function isHexColor(color: string): boolean {
  return /^#(?:[\da-f]{3}|[\da-f]{4}|[\da-f]{6}|[\da-f]{8})$/i.test(color);
}

/**
 * The displayed colour of an annotation on a dark page. Accepts CSS hex colours
 * with 3, 4, 6 or 8 digits (alpha last) and returns upper-case full-length hex.
 * Alpha is preserved and other inputs are returned unchanged.
 */
export function darkPageAnnotationColor(color: string): string {
  if (!isHexColor(color)) return color;
  let hex = color.slice(1);
  if (hex.length < 5) hex = [...hex].map((digit) => digit.repeat(2)).join('');
  const rgb = [0, 2, 4].map((start) => parseInt(hex.slice(start, start + 2), 16));
  const lightnessSum = Math.min(...rgb) + Math.max(...rgb);
  // HSL lightness >= 0.6: leave the channels alone, including saturated blues.
  if (lightnessSum >= 306) return `#${hex.toUpperCase()}`;
  // Work in rational 8-bit channel units to make half-up rounding exact. The new
  // lightness in these units is 153 + (306 - lightnessSum) * 0.275.
  const targetNumerator = 6120 + 11 * (306 - lightnessSum);
  const denominator = Math.min(lightnessSum, 510 - lightnessSum);
  const result = rgb.map((channel) => {
    // Keeping HSL hue and saturation scales every channel's distance from
    // lightness by the ratio of the target and original chroma capacities.
    const newChannel =
      denominator === 0
        ? targetNumerator / 40
        : (targetNumerator * denominator +
            (2 * channel - lightnessSum) * (10200 - targetNumerator)) /
          (40 * denominator);
    return Math.round(newChannel).toString(16).padStart(2, '0');
  });
  return `#${result.join('')}${hex.slice(6)}`.toUpperCase();
}
