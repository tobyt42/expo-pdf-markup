import type { AnnotationPoint, Marker } from '../ExpoPdfMarkup.types';
import type { PageSize } from './types';

const DEFAULT_SIZE = 28;
const MIN_TOUCH_SIZE = 44;

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === 'object';
}

function finiteNumber(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value);
}

/** Parse independently of page layout so markers supplied before loading are retained. */
export function parseMarkers(json?: string): Marker[] {
  if (!json) return [];
  try {
    const data: unknown = JSON.parse(json);
    if (!isRecord(data) || data.version !== 1 || !Array.isArray(data.markers)) return [];
    const byId = new Map<string, Marker>();
    for (const raw of data.markers as unknown[]) {
      if (
        !isRecord(raw) ||
        typeof raw.id !== 'string' ||
        !raw.id ||
        !finiteNumber(raw.page) ||
        !Number.isInteger(raw.page) ||
        raw.page < 0 ||
        !isRecord(raw.point) ||
        !finiteNumber(raw.point.x) ||
        !finiteNumber(raw.point.y) ||
        typeof raw.color !== 'string' ||
        !raw.color
      )
        continue;
      byId.set(raw.id, {
        id: raw.id,
        page: raw.page,
        point: { x: raw.point.x, y: raw.point.y },
        color: raw.color,
        variant: raw.variant === 'outlined' ? 'outlined' : 'filled',
        size: finiteNumber(raw.size) && raw.size > 0 ? raw.size : DEFAULT_SIZE,
        icon:
          raw.icon === 'arrow-back' || raw.icon === 'arrow-forward' || raw.icon === 'flag'
            ? raw.icon
            : undefined,
        text: typeof raw.text === 'string' ? Array.from(raw.text).slice(0, 3).join('') : undefined,
        label: typeof raw.label === 'string' ? raw.label : undefined,
        opacity: finiteNumber(raw.opacity) ? Math.min(1, Math.max(0, raw.opacity)) : 1,
        selected: raw.selected === true,
        pressable: raw.pressable === true,
        movable: raw.movable === true,
        accessibilityLabel:
          typeof raw.accessibilityLabel === 'string' ? raw.accessibilityLabel : undefined,
      });
    }
    return [...byId.values()];
  } catch {
    return [];
  }
}

type Rect = { x: number; y: number; width: number; height: number };

let labelMeasurementContext: CanvasRenderingContext2D | null = null;

function labelTextWidth(label: string, fontSize: number): number {
  // Use the same font for the rendered label and its hit box. The fallback covers environments
  // without a canvas implementation, for example server rendering and DOM tests.
  if (!labelMeasurementContext && typeof document !== 'undefined') {
    labelMeasurementContext = document.createElement('canvas').getContext('2d');
  }
  if (labelMeasurementContext?.measureText) {
    labelMeasurementContext.font = `bold ${fontSize}px sans-serif`;
    return labelMeasurementContext.measureText(label).width;
  }
  return Array.from(label).length * fontSize * 0.7;
}

/** Geometry in visible-page points, with the y axis down for DOM rendering. */
export function markerLayout(marker: Marker, page: PageSize, screenScale: number) {
  const size = marker.size ?? DEFAULT_SIZE;
  const x = marker.point.x;
  const y = page.pdfHeight - marker.point.y;
  const touchSize = Math.max(size, MIN_TOUCH_SIZE / screenScale);
  const circle = { x: x - size / 2, y: y - size / 2, width: size, height: size };
  const touch = { x: x - touchSize / 2, y: y - touchSize / 2, width: touchSize, height: touchSize };
  const gap = size * 0.15;
  const fontSize = size * 0.42;
  const leftRoom = Math.max(0, circle.x - gap);
  const rightRoom = Math.max(0, page.pdfWidth - circle.x - size - gap);
  const labelRight = rightRoom >= leftRoom;
  const labelWidth = Math.min(
    page.pdfWidth,
    Math.max(leftRoom, rightRoom),
    marker.label ? labelTextWidth(marker.label, fontSize) + 4 : 0
  );
  const labelHeight = Math.min(page.pdfHeight, fontSize * 1.5);
  const label: Rect | null =
    marker.label && labelWidth > 0
      ? {
          x: Math.max(
            0,
            Math.min(
              page.pdfWidth - labelWidth,
              labelRight ? circle.x + size + gap : circle.x - gap - labelWidth
            )
          ),
          y: Math.min(Math.max(0, y - labelHeight / 2), page.pdfHeight - labelHeight),
          width: labelWidth,
          height: labelHeight,
        }
      : null;
  return { circle, touch, label, fontSize };
}

function contains(rect: Rect, x: number, y: number): boolean {
  return x >= rect.x && x <= rect.x + rect.width && y >= rect.y && y <= rect.y + rect.height;
}

export function markerHitDistance(
  marker: Marker,
  page: PageSize,
  rect: DOMRect,
  x: number,
  y: number
): number {
  const scale = rect.width / page.pdfWidth;
  if (scale <= 0 || rect.height <= 0) return Infinity;
  const pointX = (x - rect.left) / scale;
  const pointY = ((y - rect.top) * page.pdfHeight) / rect.height;
  const { touch, label } = markerLayout(marker, page, scale);
  if (!contains(touch, pointX, pointY) && (!label || !contains(label, pointX, pointY)))
    return Infinity;
  return Math.hypot(
    x - (rect.left + marker.point.x * scale),
    y - (rect.bottom - (marker.point.y * rect.height) / page.pdfHeight)
  );
}

export function clampMarkerPoint(point: AnnotationPoint, page: PageSize): AnnotationPoint {
  return {
    x: Math.max(0, Math.min(page.pdfWidth, point.x)),
    y: Math.max(0, Math.min(page.pdfHeight, point.y)),
  };
}
