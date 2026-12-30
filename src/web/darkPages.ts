import { darkPageAnnotationColor } from '../darkPageAnnotationColor';

export const DARK_PAGE_BACKGROUND = '#181818';

/** Resolve browser CSS colours for rendering, including names and functional notation. */
export function darkPageCssColor(color: string): string {
  if (/^#(?:[\da-f]{3}|[\da-f]{4}|[\da-f]{6}|[\da-f]{8})$/i.test(color)) {
    return darkPageAnnotationColor(color);
  }
  if (typeof document === 'undefined') return color;
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 1;
  const ctx = canvas.getContext('2d');
  if (!ctx) return color;
  // An invalid CSS colour leaves the current fillStyle unchanged. Use two
  // sentinels, since any valid colour could equal the first one.
  ctx.fillStyle = '#010203';
  ctx.fillStyle = color;
  if (ctx.fillStyle === '#010203') {
    ctx.fillStyle = '#040506';
    ctx.fillStyle = color;
    if (ctx.fillStyle === '#040506') return color;
  }
  const normalized = ctx.fillStyle;
  if (typeof normalized === 'string') {
    if (normalized.startsWith('#')) return darkPageAnnotationColor(normalized);
    const rgba = normalized.match(/^rgba?\(\s*(\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\s*\)$/);
    if (rgba) {
      const hex = rgba
        .slice(1, 4)
        .map((value) => Number(value).toString(16).padStart(2, '0'))
        .join('');
      const converted = darkPageAnnotationColor(`#${hex}`);
      if (rgba[4] === undefined) return converted;
      const channels = [1, 3, 5].map((start) => parseInt(converted.slice(start, start + 2), 16));
      return `rgba(${channels.join(', ')}, ${rgba[4]})`;
    }
  }
  // Newer CSS colour spaces may remain in their original notation. Read the
  // browser's sRGB conversion via the same canvas used for annotations.
  ctx.fillRect(0, 0, 1, 1);
  const channels = ctx.getImageData(0, 0, 1, 1).data;
  const hex = Array.from(channels, (channel) => channel.toString(16).padStart(2, '0')).join('');
  return darkPageAnnotationColor(`#${hex}`);
}
