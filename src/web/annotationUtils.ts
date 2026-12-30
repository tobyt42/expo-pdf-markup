import type {
  Annotation,
  AnnotationBounds,
  AnnotationPoint,
  AnnotationPointArray,
  AnnotationsData,
  InkPointFormat,
} from '../ExpoPdfMarkup.types';
import { parseAnnotations } from '../parseAnnotations';
import { darkPageCssColor } from './darkPages';
import type { PdfPageMeta } from './types';

// ---------------------------------------------------------------------------
// Coordinate transforms
// ---------------------------------------------------------------------------

/** Convert canvas pixel coords → PDF user-space coords (y-up) */
export function canvasToPdf(
  canvasX: number,
  canvasY: number,
  scale: number,
  pageHeight: number
): AnnotationPoint {
  return {
    x: canvasX / scale,
    y: pageHeight - canvasY / scale,
  };
}

/** Convert PDF user-space coords (y-up) → canvas pixel coords */
export function pdfToCanvas(
  pdfX: number,
  pdfY: number,
  scale: number,
  pageHeight: number
): { x: number; y: number } {
  return {
    x: pdfX * scale,
    y: (pageHeight - pdfY) * scale,
  };
}

/**
 * Convert a PDF bounds rect (y-up, y = bottom edge) → canvas rect (y-down, y = top edge).
 * All values are in CSS pixels (not physical pixels).
 */
export function pdfBoundsToCanvas(
  bounds: AnnotationBounds,
  scale: number,
  pageHeight: number
): { x: number; y: number; width: number; height: number } {
  return {
    x: bounds.x * scale,
    y: (pageHeight - bounds.y - bounds.height) * scale,
    width: bounds.width * scale,
    height: bounds.height * scale,
  };
}

/**
 * Convert a canvas drag rect (minX/Y, maxX/Y in CSS pixels) → PDF bounds (y-up).
 * `bounds.y` is the bottom edge in PDF space, consistent with iOS/Android.
 */
export function canvasRectToPdfBounds(
  minX: number,
  minY: number,
  maxX: number,
  maxY: number,
  scale: number,
  pageHeight: number
): AnnotationBounds {
  return {
    x: minX / scale,
    y: pageHeight - maxY / scale,
    width: (maxX - minX) / scale,
    height: (maxY - minY) / scale,
  };
}

// ---------------------------------------------------------------------------
// Hit testing (ported from AnnotationHitTester.kt)
// ---------------------------------------------------------------------------

export function distanceToSegment(
  point: AnnotationPoint,
  a: AnnotationPoint,
  b: AnnotationPoint
): number {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const lenSq = dx * dx + dy * dy;
  if (lenSq === 0) {
    const px = point.x - a.x;
    const py = point.y - a.y;
    return Math.sqrt(px * px + py * py);
  }
  let t = ((point.x - a.x) * dx + (point.y - a.y) * dy) / lenSq;
  t = Math.max(0, Math.min(1, t));
  const projX = a.x + t * dx;
  const projY = a.y + t * dy;
  const ex = point.x - projX;
  const ey = point.y - projY;
  return Math.sqrt(ex * ex + ey * ey);
}

function boundsContains(bounds: AnnotationBounds, point: AnnotationPoint): boolean {
  return (
    point.x >= bounds.x &&
    point.x <= bounds.x + bounds.width &&
    point.y >= bounds.y &&
    point.y <= bounds.y + bounds.height
  );
}

export function getAnnotationOutlineBounds(annotation: Annotation): AnnotationBounds | null {
  if (annotation.type !== 'ink') {
    return annotation.bounds;
  }

  const paths = annotation.paths ?? [];
  let minX = Number.POSITIVE_INFINITY;
  let minY = Number.POSITIVE_INFINITY;
  let maxX = Number.NEGATIVE_INFINITY;
  let maxY = Number.NEGATIVE_INFINITY;

  for (const stroke of paths) {
    for (const point of stroke) {
      minX = Math.min(minX, point.x);
      minY = Math.min(minY, point.y);
      maxX = Math.max(maxX, point.x);
      maxY = Math.max(maxY, point.y);
    }
  }

  if (!Number.isFinite(minX) || !Number.isFinite(minY)) {
    return null;
  }

  const padding = Math.max(annotation.lineWidth ?? 2, 10);
  return {
    x: minX - padding,
    y: minY - padding,
    width: maxX - minX + padding * 2,
    height: maxY - minY + padding * 2,
  };
}

export function clampAnnotationTranslation(
  annotation: Annotation,
  deltaX: number,
  deltaY: number,
  pageWidth: number,
  pageHeight: number
): AnnotationPoint {
  const bounds = getAnnotationOutlineBounds(annotation);
  if (!bounds) {
    return { x: deltaX, y: deltaY };
  }

  const minDeltaX = -bounds.x;
  const maxDeltaX = pageWidth - (bounds.x + bounds.width);
  const minDeltaY = -bounds.y;
  const maxDeltaY = pageHeight - (bounds.y + bounds.height);

  return {
    x: Math.min(Math.max(deltaX, minDeltaX), maxDeltaX),
    y: Math.min(Math.max(deltaY, minDeltaY), maxDeltaY),
  };
}

export function translateAnnotation(
  annotation: Annotation,
  deltaX: number,
  deltaY: number
): Annotation {
  if (deltaX === 0 && deltaY === 0) {
    return annotation;
  }

  if (annotation.type === 'ink') {
    return {
      ...annotation,
      paths: (annotation.paths ?? []).map((stroke) =>
        stroke.map((point) => ({
          x: point.x + deltaX,
          y: point.y + deltaY,
        }))
      ),
    };
  }

  return {
    ...annotation,
    bounds: {
      ...annotation.bounds,
      x: annotation.bounds.x + deltaX,
      y: annotation.bounds.y + deltaY,
    },
  };
}

/** Return the topmost annotation hit at pdfPoint on pageIndex, or null. */
export function hitTestAnnotation(
  pdfPoint: AnnotationPoint,
  annotations: Annotation[],
  pageIndex: number
): Annotation | null {
  const onPage = annotations.filter((a) => a.page === pageIndex);
  for (let i = onPage.length - 1; i >= 0; i--) {
    const annotation = onPage[i];
    if (!annotation) continue;
    if (annotation.type === 'ink') {
      const tolerance = Math.max(annotation.lineWidth ?? 2, 10);
      const paths = annotation.paths ?? [];
      for (const stroke of paths) {
        const first = stroke[0];
        if (stroke.length === 1 && first) {
          const dx = pdfPoint.x - first.x;
          const dy = pdfPoint.y - first.y;
          if (Math.sqrt(dx * dx + dy * dy) <= tolerance) return annotation;
        }
        for (let j = 0; j < stroke.length - 1; j++) {
          const from = stroke[j];
          const to = stroke[j + 1];
          if (from && to && distanceToSegment(pdfPoint, from, to) <= tolerance) {
            return annotation;
          }
        }
      }
    } else {
      const bounds = annotation.bounds;
      if (bounds && boundsContains(bounds, pdfPoint)) return annotation;
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Canvas drawing (mirrors AnnotationRenderer.kt)
// ---------------------------------------------------------------------------

/**
 * Draw all annotations for pageIndex onto ctx.
 * meta.scale is CSS-pixels-per-PDF-point; canvas backing = CSS * devicePixelRatio,
 * but the caller should have called ctx.scale(dpr, dpr) so we work in CSS pixels here.
 */
export function drawAnnotationsOnCanvas(
  ctx: CanvasRenderingContext2D,
  annotations: Annotation[],
  pageIndex: number,
  meta: PdfPageMeta,
  options: {
    opacity?: number;
    darkPages?: boolean;
    highlightAnnotations?: boolean;
    highlightColor?: string;
    previewAnnotationId?: string | null;
    previewAnnotation?: Annotation | null;
  } = {}
): void {
  const { scale, pdfHeight } = meta;
  const pageAnnotations = annotations
    .filter((annotation) => annotation.page === pageIndex)
    .map((annotation) =>
      options.previewAnnotationId === annotation.id && options.previewAnnotation
        ? options.previewAnnotation
        : annotation
    )
    .filter((annotation) => annotation.page === pageIndex);

  const opacity = options.opacity ?? 1;
  ctx.save();
  ctx.globalAlpha = opacity;
  for (const annotation of pageAnnotations) {
    const color = options.darkPages ? darkPageCssColor(annotation.color) : annotation.color;
    switch (annotation.type) {
      case 'ink': {
        const paths = annotation.paths ?? [];
        ctx.save();
        ctx.strokeStyle = color;
        ctx.lineWidth = (annotation.lineWidth ?? 2) * scale;
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        for (const stroke of paths) {
          if (stroke.length === 0) continue;
          ctx.beginPath();
          for (let i = 0; i < stroke.length; i++) {
            const point = stroke[i];
            if (!point) continue;
            const { x, y } = pdfToCanvas(point.x, point.y, scale, pdfHeight);
            if (i === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
          }
          ctx.stroke();
        }
        ctx.restore();
        break;
      }
      case 'highlight': {
        const bounds = annotation.bounds;
        if (!bounds) break;
        const rect = pdfBoundsToCanvas(bounds, scale, pdfHeight);
        ctx.save();
        ctx.globalAlpha = (annotation.alpha ?? 0.5) * opacity;
        ctx.fillStyle = color;
        ctx.fillRect(rect.x, rect.y, rect.width, rect.height);
        ctx.restore();
        break;
      }
      case 'underline': {
        const bounds = annotation.bounds;
        if (!bounds) break;
        // Underline sits at the bottom of bounds (PDF y = bounds.y = bottom edge)
        const left = bounds.x * scale;
        const bottom = (pdfHeight - bounds.y) * scale;
        const right = left + bounds.width * scale;
        ctx.save();
        ctx.strokeStyle = color;
        ctx.lineWidth = scale;
        ctx.beginPath();
        ctx.moveTo(left, bottom);
        ctx.lineTo(right, bottom);
        ctx.stroke();
        ctx.restore();
        break;
      }
      case 'text':
      case 'freeText': {
        const bounds = annotation.bounds;
        const text = annotation.contents;
        if (!bounds || !text) break;
        const fontSize = (annotation.fontSize ?? 16) * scale;
        ctx.save();
        ctx.fillStyle = color;
        ctx.font = `${fontSize}px ${annotation.fontFamily ?? 'sans-serif'}`;
        const canvasTop = (pdfHeight - bounds.y - bounds.height) * scale;
        ctx.fillText(text, bounds.x * scale, canvasTop + fontSize);
        ctx.restore();
        break;
      }
      case 'stamp': {
        const bounds = annotation.bounds;
        if (!bounds || !annotation.text) break;
        const rect = pdfBoundsToCanvas(bounds, scale, pdfHeight);
        ctx.save();
        ctx.fillStyle = color;
        ctx.font = `${rect.height * 0.7}px sans-serif`;
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText(annotation.text, rect.x + rect.width / 2, rect.y + rect.height / 2);
        ctx.restore();
        break;
      }
    }
  }

  ctx.restore();

  if (!options.highlightAnnotations) {
    return;
  }

  for (const annotation of pageAnnotations) {
    const bounds = getAnnotationOutlineBounds(annotation);
    if (!bounds) continue;
    const rect = pdfBoundsToCanvas(bounds, scale, pdfHeight);
    ctx.save();
    const outlineColor = options.highlightColor ?? '#0A84FF';
    ctx.strokeStyle = options.darkPages ? darkPageCssColor(outlineColor) : outlineColor;
    ctx.lineWidth = 1.5;
    ctx.setLineDash([6, 4]);
    ctx.strokeRect(rect.x, rect.y, rect.width, rect.height);
    ctx.restore();
  }
}

// ---------------------------------------------------------------------------
// Serialization
// ---------------------------------------------------------------------------

/** Validate values consumed by canvas and font rendering. The public parser already
 * normalizes malformed ink points; keep that tolerance for array-form paths. */
function hasReadableAppearance(annotation: Annotation): boolean {
  if (!annotation || typeof annotation !== 'object' || typeof annotation.color !== 'string') {
    return false;
  }

  const optionalNumber = (value: unknown) =>
    value == null || (typeof value === 'number' && Number.isFinite(value));
  const optionalString = (value: unknown) => value == null || typeof value === 'string';
  if (annotation.type === 'ink') {
    return (
      (annotation.paths == null || Array.isArray(annotation.paths)) &&
      optionalNumber(annotation.lineWidth)
    );
  }

  const bounds = annotation.bounds;
  if (
    bounds != null &&
    ![bounds.x, bounds.y, bounds.width, bounds.height].every(
      (value) => typeof value === 'number' && Number.isFinite(value)
    )
  ) {
    return false;
  }
  switch (annotation.type) {
    case 'highlight':
      return optionalNumber(annotation.alpha);
    case 'text':
    case 'freeText':
      return (
        optionalNumber(annotation.fontSize) &&
        optionalString(annotation.fontFamily) &&
        optionalString(annotation.contents)
      );
    case 'stamp':
      return optionalString(annotation.text);
    default:
      return true;
  }
}

/** Forgiving variant of the public parser: malformed input becomes an empty set. */
export function parseAnnotationsOrEmpty(
  json?: string,
  { preserveDuplicateIds = false }: { preserveDuplicateIds?: boolean } = {}
): AnnotationsData {
  if (!json) return { version: 1, annotations: [] };
  let data: AnnotationsData;
  try {
    data = parseAnnotations(json);
  } catch {
    return { version: 1, annotations: [] };
  }
  if (preserveDuplicateIds) {
    // A read-only set can be supplied independently of the editable one. An unreadable
    // annotation set must not throw during rendering or partially replace the previous layer.
    return data.annotations.every(hasReadableAppearance) ? data : { version: 1, annotations: [] };
  }
  // Deduplicate by id — last wins
  const seen = new Map<string, Annotation>();
  for (const a of data.annotations) {
    seen.set(a.id, a);
  }
  return { version: 1, annotations: Array.from(seen.values()) };
}

/**
 * Round a coordinate to the nearest 0.1 pt, matching the iOS and Android writers:
 * scale by 10 in double precision, round half away from zero, divide by 10.
 * Negative zero becomes zero so it is written as `0`.
 */
function roundInkCoordinate(value: number): number {
  const scaled = value * 10;
  const rounded = Math.sign(scaled) * Math.round(Math.abs(scaled));
  return rounded / 10 + 0;
}

/**
 * Round each ink point to 0.1 pt and drop consecutive duplicates (compared after
 * rounding). A stroke that collapses to one point keeps two identical points so it
 * still draws as a dot; strokes that started with fewer points are left that short.
 */
function cleanUpInkStroke(stroke: AnnotationPoint[]): AnnotationPoint[] {
  const cleaned: AnnotationPoint[] = [];
  for (const point of stroke) {
    const rounded = { x: roundInkCoordinate(point.x), y: roundInkCoordinate(point.y) };
    const previous = cleaned[cleaned.length - 1];
    if (previous && previous.x === rounded.x && previous.y === rounded.y) continue;
    cleaned.push(rounded);
  }
  if (stroke.length >= 2 && cleaned.length === 1) {
    cleaned.push({ ...cleaned[0]! });
  }
  return cleaned;
}

export type SerializeOptions = {
  /** How ink points are written; defaults to object form. */
  inkPointFormat?: InkPointFormat;
};

/**
 * Write an annotation set. Ink points are cleaned up here, and only here: in memory
 * they keep full precision. Bounds and every non-ink field are written unchanged.
 */
export function serializeAnnotations(
  data: AnnotationsData,
  { inkPointFormat = 'object' }: SerializeOptions = {}
): string {
  const writeStroke = (stroke: AnnotationPoint[]): (AnnotationPoint | AnnotationPointArray)[] => {
    const cleaned = cleanUpInkStroke(stroke);
    return inkPointFormat === 'array'
      ? cleaned.map((p): AnnotationPointArray => [p.x, p.y])
      : cleaned;
  };
  return JSON.stringify({
    ...data,
    annotations: data.annotations.map((annotation) =>
      annotation.type === 'ink'
        ? { ...annotation, paths: (annotation.paths ?? []).map(writeStroke) }
        : annotation
    ),
  });
}

export function newAnnotationId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return Math.random().toString(36).slice(2) + Date.now().toString(36);
}
