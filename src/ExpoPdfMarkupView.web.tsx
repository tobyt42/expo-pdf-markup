import * as pdfjs from 'pdfjs-dist';
import type { PDFDocumentProxy, PDFPageProxy } from 'pdfjs-dist';
import * as React from 'react';

import type {
  Annotation,
  AnnotationMode,
  AnnotationPoint,
  ExpoPdfMarkupViewProps,
  Marker,
  ShowPointOptions,
  ViewPosition,
  TextAnnotation,
  TextInputRequest,
} from './ExpoPdfMarkup.types';
import {
  clampAnnotationTranslation,
  canvasRectToPdfBounds,
  canvasToPdf,
  drawAnnotationsOnCanvas,
  hitTestAnnotation,
  newAnnotationId,
  parseAnnotationsOrEmpty,
  pdfToCanvas,
  serializeAnnotations,
  translateAnnotation,
} from './web/annotationUtils';
import {
  BOUNCE_PX,
  EDGE_RESISTANCE,
  TAP_SLOP_PX,
  isViewShown,
  ownsArrowKeys,
  keyTurnFor,
  canGestureTurn,
  classifySwipe,
  classifyTap,
  releaseVelocityX,
  resolveTurn,
  slideOffsetFor,
  type PointerSample,
  type TurnDirection,
} from './web/bookMode';
import { computePageMetas } from './web/layout';
import { clampMarkerPoint, markerHitDistance, parseMarkers } from './web/markers';
import { MarkerLayer, markerPulseStyles } from './web/MarkerLayer';
import { darkPageCssColor } from './web/darkPages';
import type { PageSize, PdfPageMeta } from './web/types';

// Configure pdfjs worker once at module level (consumers can override before mounting)
if (!pdfjs.GlobalWorkerOptions.workerSrc) {
  // Default: served from public/ by withPdfMarkup() in metro.js.
  // Relative URL so the worker resolves correctly regardless of the sub-path
  // the app is hosted at (e.g. /example/ on GitHub Pages).
  // Override with setPdfJsWorkerSrc() if using a different bundler or CDN.
  pdfjs.GlobalWorkerOptions.workerSrc = './pdf.worker.min.mjs';
}

/** Allow consumers to override the pdfjs worker URL before mounting the view. */
export function setPdfJsWorkerSrc(url: string): void {
  pdfjs.GlobalWorkerOptions.workerSrc = url;
}

// pdfjs-dist v6 decodes image data (JBIG2/CCITT fax, JPEG2000, ICC) in
// WebAssembly and must be told where the .wasm files live. withPdfMarkup() in
// metro.js copies them to public/wasm/. Relative URL so the worker resolves it
// regardless of the sub-path the app is hosted at. Override with
// setPdfJsWasmUrl() for a different bundler or CDN.
let wasmUrl = './wasm/';

/** Allow consumers to override the pdfjs WebAssembly directory URL before mounting the view. */
export function setPdfJsWasmUrl(url: string): void {
  wasmUrl = url;
}

// ---------------------------------------------------------------------------
// Zoom constants
// ---------------------------------------------------------------------------

const MIN_ZOOM = 1;
const MAX_ZOOM = 5;

// ---------------------------------------------------------------------------
// PageView
// ---------------------------------------------------------------------------

type PageViewProps = {
  doc: PDFDocumentProxy;
  pageIndex: number;
  meta: PdfPageMeta;
  annotations: Annotation[];
  readOnlyAnnotations: Annotation[];
  readOnlyAnnotationsOpacity: number;
  markers: Marker[];
  markerKeyboardEnabled: boolean;
  pulsingMarkers: ReadonlySet<string>;
  onMarkerPress: (id: string) => void;
  markerGesture: (pointerId: number) => MarkerGesture | null;
  annotationMode: AnnotationMode;
  annotationColor: string;
  darkPages: boolean;
  annotationLineWidth: number;
  stampText?: string;
  stampSize: number;
  zoomLevel: number;
  onAnnotationAdded: (annotation: Annotation) => void;
  onAnnotationRemoved: (id: string) => void;
  onAnnotationUpdated: (annotation: Annotation) => void;
  onTextInputRequested: (
    request: TextInputRequest,
    annotation: TextAnnotation | null
  ) => void | Promise<void>;
  containerRef: (el: HTMLDivElement | null) => void;
};

/** CSS @font-face fonts may need loading explicitly before drawing onto a canvas. */
function annotationFontFamilies(annotations: Annotation[], pageIndex: number): string[] {
  return [
    ...new Set(
      annotations
        .filter(
          (a): a is TextAnnotation =>
            a.page === pageIndex && (a.type === 'text' || a.type === 'freeText')
        )
        .map((a) => a.fontFamily)
        .filter((f): f is string => Boolean(f))
    ),
  ];
}

function PageView({
  doc,
  pageIndex,
  meta,
  annotations,
  readOnlyAnnotations,
  readOnlyAnnotationsOpacity,
  markers,
  markerKeyboardEnabled,
  pulsingMarkers,
  onMarkerPress,
  markerGesture,
  annotationMode,
  annotationColor,
  darkPages,
  annotationLineWidth,
  stampText,
  stampSize,
  zoomLevel,
  onAnnotationAdded,
  onAnnotationRemoved,
  onAnnotationUpdated,
  onTextInputRequested,
  containerRef,
}: PageViewProps) {
  const pdfCanvasRef = React.useRef<HTMLCanvasElement>(null);
  const readOnlyCanvasRef = React.useRef<HTMLCanvasElement>(null);
  const annotCanvasRef = React.useRef<HTMLCanvasElement>(null);
  const pageRef = React.useRef<PDFPageProxy | null>(null);
  const renderTaskRef = React.useRef<ReturnType<PDFPageProxy['render']> | null>(null);
  const pointerDownRef = React.useRef(false);
  const deferredAnnotationRef = React.useRef<{ point: AnnotationPoint; pointerId: number } | null>(
    null
  );
  const inkPointsRef = React.useRef<{ x: number; y: number }[]>([]);
  const dragStartRef = React.useRef<{ x: number; y: number } | null>(null);
  const dragCurrentRef = React.useRef<{ x: number; y: number } | null>(null);
  const moveTargetRef = React.useRef<Annotation | null>(null);
  const moveStartPdfRef = React.useRef<{ x: number; y: number } | null>(null);
  const movePreviewRef = React.useRef<Annotation | null>(null);

  const dpr = typeof window === 'undefined' ? 1 : window.devicePixelRatio || 1;
  const cssWidth = meta.canvasWidth / dpr;
  const cssHeight = meta.canvasHeight / dpr;
  const showEditingHighlights = annotationMode === 'move' || annotationMode === 'eraser';

  // Render PDF page onto pdfCanvas
  React.useEffect(() => {
    let cancelled = false;
    async function render() {
      const canvas = pdfCanvasRef.current;
      if (!canvas) return;
      canvas.dataset.pdfRenderState = 'pending';
      renderTaskRef.current?.cancel();
      renderTaskRef.current = null;
      try {
        const page = await doc.getPage(pageIndex + 1);
        if (cancelled) {
          page.cleanup();
          return;
        }
        pageRef.current = page;
        canvas.width = meta.canvasWidth;
        canvas.height = meta.canvasHeight;
        const ctx = canvas.getContext('2d');
        if (!ctx) {
          canvas.dataset.pdfRenderState = 'error';
          return;
        }
        const viewport = page.getViewport({ scale: meta.scale * dpr });
        const task = page.render({ canvas: null, canvasContext: ctx, viewport });
        renderTaskRef.current = task;
        await task.promise;
        if (!cancelled) canvas.dataset.pdfRenderState = 'complete';
      } catch (error) {
        if (!cancelled) {
          canvas.dataset.pdfRenderState = 'error';
          console.error('PDF page rendering failed', error);
        }
      }
    }
    render();
    return () => {
      cancelled = true;
      renderTaskRef.current?.cancel();
    };
  }, [doc, pageIndex, meta, dpr]);

  const readOnlyPageAnnotations = React.useMemo(
    () => readOnlyAnnotations.filter((annotation) => annotation.page === pageIndex),
    [readOnlyAnnotations, pageIndex]
  );
  React.useEffect(() => {
    const canvas = readOnlyCanvasRef.current;
    if (!canvas) return;
    let cancelled = false;
    function redraw(canvas: HTMLCanvasElement) {
      if (cancelled) return;
      canvas.width = meta.canvasWidth;
      canvas.height = meta.canvasHeight;
      const ctx = canvas.getContext('2d');
      if (!ctx) return;
      ctx.scale(dpr, dpr);
      drawAnnotationsOnCanvas(ctx, readOnlyPageAnnotations, pageIndex, meta, {
        opacity: readOnlyAnnotationsOpacity,
        darkPages,
      });
    }
    redraw(canvas);
    const fontFamilies = annotationFontFamilies(readOnlyPageAnnotations, pageIndex);
    if (fontFamilies.length && typeof document !== 'undefined' && document.fonts) {
      Promise.all(fontFamilies.map((f) => document.fonts.load(`16px ${f}`))).then(
        () => redraw(canvas),
        () => redraw(canvas)
      );
    }
    return () => {
      cancelled = true;
    };
  }, [readOnlyPageAnnotations, readOnlyAnnotationsOpacity, pageIndex, meta, dpr, darkPages]);

  // Draw annotations on annotCanvas
  const redrawAnnotations = React.useCallback(
    (liveInkPoints?: { x: number; y: number }[], dragRect?: DOMRect) => {
      const canvas = annotCanvasRef.current;
      if (!canvas) return;
      canvas.width = meta.canvasWidth;
      canvas.height = meta.canvasHeight;
      const ctx = canvas.getContext('2d');
      if (!ctx) return;
      ctx.scale(dpr, dpr);
      drawAnnotationsOnCanvas(ctx, annotations, pageIndex, meta, {
        highlightAnnotations: showEditingHighlights,
        darkPages,
        previewAnnotationId: moveTargetRef.current?.id ?? null,
        previewAnnotation: movePreviewRef.current,
      });
      // Live ink preview
      if (liveInkPoints && liveInkPoints.length > 1) {
        ctx.save();
        ctx.strokeStyle = darkPages ? darkPageCssColor(annotationColor) : annotationColor;
        ctx.lineWidth = annotationLineWidth * meta.scale;
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        ctx.beginPath();
        for (let i = 0; i < liveInkPoints.length; i++) {
          const pt = liveInkPoints[i];
          if (!pt) continue;
          if (i === 0) ctx.moveTo(pt.x, pt.y);
          else ctx.lineTo(pt.x, pt.y);
        }
        ctx.stroke();
        ctx.restore();
      }
      // Live drag rect preview (highlight/underline)
      if (dragRect) {
        ctx.save();
        ctx.strokeStyle = darkPages ? darkPageCssColor(annotationColor) : annotationColor;
        ctx.lineWidth = 1;
        ctx.setLineDash([4, 4]);
        ctx.strokeRect(dragRect.x, dragRect.y, dragRect.width, dragRect.height);
        ctx.restore();
      }
    },
    [
      annotations,
      pageIndex,
      meta,
      dpr,
      annotationColor,
      annotationLineWidth,
      showEditingHighlights,
      darkPages,
    ]
  );

  React.useEffect(() => {
    // CSS @font-face fonts (e.g. loaded via expo-font on web) may not be available to canvas
    // until explicitly requested via document.fonts.load(). Collect the unique font families
    // used by text annotations on this page and load them before drawing.
    const fontFamilies = annotationFontFamilies(annotations, pageIndex);
    let cancelled = false;
    function redraw() {
      if (cancelled) return;
      const start = dragStartRef.current;
      const current = dragCurrentRef.current;
      const dragRect =
        pointerDownRef.current && start && current
          ? new DOMRect(
              Math.min(start.x, current.x),
              Math.min(start.y, current.y),
              Math.abs(start.x - current.x),
              Math.abs(start.y - current.y)
            )
          : undefined;
      redrawAnnotations(pointerDownRef.current ? inkPointsRef.current : undefined, dragRect);
    }
    if (fontFamilies.length > 0 && typeof document !== 'undefined') {
      Promise.all(fontFamilies.map((f) => document.fonts.load(`16px ${f}`))).then(redraw, redraw);
    } else {
      redraw();
    }
    return () => {
      cancelled = true;
    };
  }, [redrawAnnotations, annotations, pageIndex]);

  function getCanvasPoint(e: React.PointerEvent<HTMLDivElement>): AnnotationPoint {
    const rect = annotCanvasRef.current!.getBoundingClientRect();
    return { x: (e.clientX - rect.left) / zoomLevel, y: (e.clientY - rect.top) / zoomLevel };
  }

  function startAnnotation(pt: AnnotationPoint, pointerId?: number) {
    if (annotationMode === 'ink') {
      pointerDownRef.current = true;
      inkPointsRef.current = [pt];
    } else if (annotationMode === 'highlight' || annotationMode === 'underline') {
      pointerDownRef.current = true;
      dragStartRef.current = pt;
      dragCurrentRef.current = pt;
    } else if (annotationMode === 'move') {
      const pdfPoint = canvasToPdf(pt.x, pt.y, meta.scale, meta.pdfHeight);
      const hit = hitTestAnnotation(pdfPoint, annotations, pageIndex);
      if (!hit) return;
      pointerDownRef.current = true;
      moveTargetRef.current = hit;
      moveStartPdfRef.current = pdfPoint;
      movePreviewRef.current = hit;
      redrawAnnotations();
    } else {
      return;
    }
    if (pointerId !== undefined) annotCanvasRef.current?.setPointerCapture(pointerId);
  }

  function handlePointerDown(e: React.PointerEvent<HTMLDivElement>) {
    deferredAnnotationRef.current = null;
    if (annotationMode === 'none') return;
    const point = getCanvasPoint(e);
    if (markerGesture(e.pointerId)) {
      // A marker press wins over the tool. A later drag starts the tool at the original point.
      deferredAnnotationRef.current = { point, pointerId: e.pointerId };
      try {
        annotCanvasRef.current?.setPointerCapture(e.pointerId);
      } catch {
        // The pointer may already be gone in a synthetic event.
      }
      return;
    }
    startAnnotation(point, e.pointerId);
  }

  function resumeDeferredAnnotation(e: React.PointerEvent<HTMLDivElement>): boolean {
    const deferred = deferredAnnotationRef.current;
    if (!deferred || deferred.pointerId !== e.pointerId) return true;
    const gesture = markerGesture(e.pointerId);
    if (!gesture) {
      deferredAnnotationRef.current = null;
      return false;
    }
    if (!gesture.moved && !(e.type === 'pointerup' && !gesture.marker.pressable)) return false;
    deferredAnnotationRef.current = null;
    if (
      deferred.point.x < 0 ||
      deferred.point.x > cssWidth ||
      deferred.point.y < 0 ||
      deferred.point.y > cssHeight
    )
      return false;
    startAnnotation(deferred.point, e.type === 'pointerup' ? undefined : deferred.pointerId);
    return true;
  }

  function handlePointerMove(e: React.PointerEvent<HTMLDivElement>) {
    if (!resumeDeferredAnnotation(e) || !pointerDownRef.current) return;
    const pt = getCanvasPoint(e);
    if (annotationMode === 'ink') {
      inkPointsRef.current.push(pt);
      redrawAnnotations(inkPointsRef.current);
    } else if (annotationMode === 'highlight' || annotationMode === 'underline') {
      dragCurrentRef.current = pt;
      const start = dragStartRef.current!;
      const minX = Math.min(start.x, pt.x);
      const minY = Math.min(start.y, pt.y);
      const w = Math.abs(pt.x - start.x);
      const h = Math.abs(pt.y - start.y);
      redrawAnnotations(undefined, new DOMRect(minX, minY, w, h));
    } else if (annotationMode === 'move') {
      const target = moveTargetRef.current;
      const startPdfPoint = moveStartPdfRef.current;
      if (!target || !startPdfPoint) return;
      const pdfPoint = canvasToPdf(pt.x, pt.y, meta.scale, meta.pdfHeight);
      const delta = clampAnnotationTranslation(
        target,
        pdfPoint.x - startPdfPoint.x,
        pdfPoint.y - startPdfPoint.y,
        meta.pdfWidth,
        meta.pdfHeight
      );
      movePreviewRef.current = translateAnnotation(target, delta.x, delta.y);
      redrawAnnotations();
    }
  }

  function handlePointerUp(e: React.PointerEvent<HTMLDivElement>) {
    if (!resumeDeferredAnnotation(e)) return;
    if (
      !pointerDownRef.current &&
      annotationMode !== 'text' &&
      annotationMode !== 'eraser' &&
      annotationMode !== 'stamp'
    )
      return;
    pointerDownRef.current = false;
    const pt = getCanvasPoint(e);
    const { scale, pdfHeight } = meta;

    if (annotationMode === 'ink') {
      const cssPoints = inkPointsRef.current;
      inkPointsRef.current = [];
      if (cssPoints.length === 0) return;
      const pdfPoints = cssPoints.map((p) => canvasToPdf(p.x, p.y, scale, pdfHeight));
      onAnnotationAdded({
        id: newAnnotationId(),
        type: 'ink',
        page: pageIndex,
        color: annotationColor,
        lineWidth: annotationLineWidth,
        paths: [pdfPoints],
        createdAt: Date.now(),
      });
    } else if (annotationMode === 'highlight' || annotationMode === 'underline') {
      const start = dragStartRef.current;
      dragStartRef.current = null;
      dragCurrentRef.current = null;
      if (!start) return;
      const minX = Math.min(start.x, pt.x);
      const minY = Math.min(start.y, pt.y);
      const maxX = Math.max(start.x, pt.x);
      const maxY = Math.max(start.y, pt.y);
      if (maxX - minX < 2 || maxY - minY < 2) return;
      const bounds = canvasRectToPdfBounds(minX, minY, maxX, maxY, scale, pdfHeight);
      if (annotationMode === 'highlight') {
        onAnnotationAdded({
          id: newAnnotationId(),
          type: 'highlight',
          page: pageIndex,
          color: annotationColor,
          alpha: 0.5,
          bounds,
          createdAt: Date.now(),
        });
      } else {
        onAnnotationAdded({
          id: newAnnotationId(),
          type: 'underline',
          page: pageIndex,
          color: annotationColor,
          bounds,
          createdAt: Date.now(),
        });
      }
    } else if (annotationMode === 'move') {
      const target = moveTargetRef.current;
      const preview = movePreviewRef.current;
      moveTargetRef.current = null;
      moveStartPdfRef.current = null;
      movePreviewRef.current = null;
      if (target && preview && preview !== target) {
        onAnnotationUpdated(preview);
      } else {
        redrawAnnotations();
      }
    } else if (annotationMode === 'text') {
      const pdfPoint = canvasToPdf(pt.x, pt.y, scale, pdfHeight);
      const hit = hitTestAnnotation(pdfPoint, annotations, pageIndex);
      const annotation =
        hit?.type === 'text' || hit?.type === 'freeText' ? (hit as TextAnnotation) : null;
      onTextInputRequested(
        {
          mode: annotation ? 'edit' : 'create',
          page: pageIndex,
          point: pdfPoint,
          currentText: annotation?.contents,
        },
        annotation
      );
    } else if (annotationMode === 'eraser') {
      const pdfPoint = canvasToPdf(pt.x, pt.y, scale, pdfHeight);
      const hit = hitTestAnnotation(pdfPoint, annotations, pageIndex);
      if (hit) onAnnotationRemoved(hit.id);
    } else if (annotationMode === 'stamp') {
      if (!stampText) return;
      const pdfPoint = canvasToPdf(pt.x, pt.y, scale, pdfHeight);
      const half = stampSize / 2;
      onAnnotationAdded({
        id: newAnnotationId(),
        type: 'stamp',
        page: pageIndex,
        color: annotationColor,
        bounds: {
          x: pdfPoint.x - half,
          y: pdfPoint.y - half,
          width: stampSize,
          height: stampSize,
        },
        text: stampText,
        createdAt: Date.now(),
      });
    }
  }

  const pointerEvents = annotationMode === 'none' ? 'none' : 'auto';
  const cursor =
    annotationMode === 'move'
      ? 'grab'
      : annotationMode === 'eraser'
        ? 'not-allowed'
        : annotationMode === 'stamp'
          ? 'copy'
          : 'crosshair';

  return (
    <div
      ref={containerRef}
      data-pdf-page={pageIndex}
      onPointerDown={handlePointerDown}
      onPointerMove={handlePointerMove}
      onPointerUp={handlePointerUp}
      onPointerCancel={() => {
        deferredAnnotationRef.current = null;
      }}
      style={{ position: 'relative', width: cssWidth, height: cssHeight, margin: '0 auto' }}
    >
      <canvas
        ref={pdfCanvasRef}
        data-pdf-layer="pdf"
        data-pdf-render-state="pending"
        style={{
          position: 'absolute',
          top: 0,
          left: 0,
          width: cssWidth,
          height: cssHeight,
          pointerEvents: 'none',
          filter: darkPages ? 'invert(0.905)' : undefined,
        }}
      />
      {readOnlyPageAnnotations.length > 0 && (
        <canvas
          ref={readOnlyCanvasRef}
          data-pdf-layer="read-only-annotations"
          style={{
            position: 'absolute',
            top: 0,
            left: 0,
            width: cssWidth,
            height: cssHeight,
            pointerEvents: 'none',
          }}
        />
      )}
      <canvas
        ref={annotCanvasRef}
        data-pdf-layer="annotations"
        style={{
          position: 'absolute',
          top: 0,
          left: 0,
          width: cssWidth,
          height: cssHeight,
          cursor,
          pointerEvents,
        }}
      />
      <MarkerLayer
        markers={markers.filter((marker) => marker.page === pageIndex)}
        meta={meta}
        zoomLevel={zoomLevel}
        keyboardEnabled={markerKeyboardEnabled}
        darkPages={darkPages}
        pulsing={pulsingMarkers}
        onPress={onMarkerPress}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Main component
// ---------------------------------------------------------------------------

/** Duration of the book mode slide, in ms. */
const TURN_DURATION_MS = 250;
const MAX_PRESS_DURATION_MS = 500;
const DOUBLE_TAP_INTERVAL_MS = 300;
const DOUBLE_TAP_SLOP_PX = 25;

type PositionMove = {
  options: ShowPointOptions;
  restoreZoom?: number;
  resolve: (arrived: boolean) => void;
  frame: number | null;
  fitBookSlide: boolean;
};

/** Read the page closest to the top of the viewport, including points in page margins. */
function readViewPosition(
  view: HTMLDivElement,
  pageContainers: (HTMLDivElement | null)[],
  metas: PdfPageMeta[],
  zoom: number,
  bookPage?: number,
  bookSlideOffset = 0
): ViewPosition | null {
  const viewRect = view.getBoundingClientRect();
  const left = viewRect.left + view.clientLeft;
  const top = viewRect.top + view.clientTop;
  let nearest = Infinity;
  let position: ViewPosition | null = null;
  for (let page = 0; page < metas.length; page++) {
    if (bookPage !== undefined && bookPage !== page) continue;
    const container = pageContainers[page];
    const meta = metas[page]!;
    if (!container) continue;
    const rect = container.getBoundingClientRect();
    const distance = Math.max(0, rect.top - top, top - rect.bottom);
    if (distance >= nearest) continue;
    nearest = distance;
    position = {
      page,
      point: canvasToPdf(
        left - rect.left + bookSlideOffset,
        top - rect.top,
        meta.scale * zoom,
        meta.pdfHeight
      ),
      zoom,
    };
    if (distance === 0) break;
  }
  return position;
}

function clampScroll(value: number, extent: number, viewport: number): number {
  return Math.max(0, Math.min(value, extent - viewport));
}

/** Scrolling can expose a classic scrollbar, changing the content box before ResizeObserver fires. */
function isCurrentLayout(view: HTMLDivElement, size: { width: number; height: number }): boolean {
  const style = window.getComputedStyle(view);
  const width =
    view.clientWidth - (parseFloat(style.paddingLeft) || 0) - (parseFloat(style.paddingRight) || 0);
  const height =
    view.clientHeight -
    (parseFloat(style.paddingTop) || 0) -
    (parseFloat(style.paddingBottom) || 0);
  // clientWidth/Height are rounded to whole CSS pixels, unlike ResizeObserver contentRect.
  return Math.abs(width - size.width) <= 1 && Math.abs(height - size.height) <= 1;
}

type PageGesture = {
  startedAt: number;
  reportPress: boolean;
  startX: number;
  startY: number;
  lastX: number;
  lastY: number;
  /** Book turns drag sideways, book pans scroll a zoomed page, and continuous presses just observe. */
  kind: 'turn' | 'pan' | 'press';
  moved: boolean;
  /** Recent positions, oldest first, for the speed at release. */
  samples: PointerSample[];
};

type MarkerGesture = {
  marker: Marker;
  pointerId: number;
  startX: number;
  startY: number;
  startedAt: number;
  moved: boolean;
};

type PendingPagePress = {
  page: number;
  point: AnnotationPoint;
  clientX: number;
  clientY: number;
  timeStamp: number;
  waitingForSecondUp: boolean;
  timer: ReturnType<typeof setTimeout>;
};

function containsPoint(rect: DOMRect, x: number, y: number): boolean {
  return x >= rect.left && x <= rect.right && y >= rect.top && y <= rect.bottom;
}

export default function ExpoPdfMarkupView(props: ExpoPdfMarkupViewProps) {
  const {
    ref,
    source,
    displayMode = 'continuous',
    page: propPage,
    backgroundColor = '#f0f0f0',
    darkPages = false,
    annotations: annotationsProp,
    markers: markersProp,
    onMarkerPress,
    onMarkerMoved,
    readOnlyAnnotations: readOnlyAnnotationsProp,
    readOnlyAnnotationsOpacity = 1,
    inkPointFormat = 'object',
    annotationMode = 'none',
    annotationColor = '#FF0000',
    annotationLineWidth = 2,
    annotationFontFamily,
    stampText,
    stampSize = 48,
    onPageChanged,
    onPagePress,
    edgeTapsTurnPages = true,
    onLoadComplete,
    onError,
    onAnnotationsChanged,
    onTextInputRequested,
    style,
  } = props;

  const isBook = displayMode === 'book';
  const scrollContainerRef = React.useRef<HTMLDivElement>(null);
  const [containerSize, setContainerSize] = React.useState({ width: 0, height: 0 });
  const containerWidth = containerSize.width;
  const [doc, setDoc] = React.useState<PDFDocumentProxy | null>(null);
  const [pageSizes, setPageSizes] = React.useState<PageSize[]>([]);
  const [annotations, setAnnotations] = React.useState<Annotation[]>([]);
  const [markers, setMarkers] = React.useState(() => parseMarkers(markersProp));
  const markerGestureRef = React.useRef<MarkerGesture | null>(null);
  const [pulsingMarkers, setPulsingMarkers] = React.useState<ReadonlySet<string>>(new Set());
  const pulseTimers = React.useRef(new Map<string, ReturnType<typeof setTimeout>>());
  React.useEffect(() => {
    const timers = pulseTimers.current;
    return () => {
      for (const timer of timers.values()) clearTimeout(timer);
      timers.clear();
    };
  }, [source, markersProp]);
  const [markerPreview, setMarkerPreview] = React.useState<{
    id: string;
    point: AnnotationPoint;
  } | null>(null);
  const [markerInput, setMarkerInput] = React.useState({ source, json: markersProp });
  if (markerInput.source !== source || markerInput.json !== markersProp) {
    setMarkerInput({ source, json: markersProp });
    setMarkerPreview(null);
    setPulsingMarkers(new Set());
    setMarkers(parseMarkers(markersProp));
  }
  React.useLayoutEffect(() => {
    markerGestureRef.current = null;
  }, [markersProp, source]);
  const readOnlyAnnotations = React.useMemo(
    () =>
      parseAnnotationsOrEmpty(readOnlyAnnotationsProp, { preserveDuplicateIds: true }).annotations,
    [readOnlyAnnotationsProp]
  );
  const lastAnnotationsJsonRef = React.useRef<string | undefined>(undefined);
  const pageContainerRefs = React.useRef<(HTMLDivElement | null)[]>([]);
  const docRef = React.useRef<PDFDocumentProxy | null>(null);
  const loadingSourceRef = React.useRef<string | null>(null);
  const [zoomLevel, setZoomLevel] = React.useState(1);
  const zoomRef = React.useRef(1);
  const zoomFrameRef = React.useRef<number | null>(null);
  const pendingPositionMoveRef = React.useRef<PositionMove | null>(null);
  const [positionMove, setPositionMove] = React.useState<PositionMove | null>(null);
  const [fitSlideTarget, setFitSlideTarget] = React.useState<number | null>(null);

  // Book mode slide: horizontal offset of the page strip, and whether it animates there.
  const [slide, setSlide] = React.useState({ offset: 0, animated: false });
  const slideOffsetRef = React.useRef(0);
  const setSlideOffset = React.useCallback((offset: number, animated: boolean) => {
    slideOffsetRef.current = offset;
    setSlide((prev) =>
      prev.offset === offset && prev.animated === animated ? prev : { offset, animated }
    );
  }, []);

  const completePositionMove = React.useCallback(
    (arrived: boolean) => {
      const move = pendingPositionMoveRef.current;
      if (!move) return;
      pendingPositionMoveRef.current = null;
      if (move.frame != null) cancelAnimationFrame(move.frame);
      if (move.fitBookSlide) {
        setSlideOffset(0, false);
        setFitSlideTarget(null);
      }
      move.resolve(arrived);
    },
    [setSlideOffset]
  );

  const cancelPositionMove = React.useCallback(
    () => completePositionMove(false),
    [completePositionMove]
  );

  const cancelZoomFrame = React.useCallback(() => {
    if (zoomFrameRef.current != null) cancelAnimationFrame(zoomFrameRef.current);
    zoomFrameRef.current = null;
  }, []);

  // The page the reader is on, shared by both modes so switching mode keeps it. The ref is read
  // by the turn path, so quick turns in a row see the latest page before React re-renders.
  const [currentPage, setCurrentPage] = React.useState(0);
  const currentPageRef = React.useRef(0);
  const lastReportedPageRef = React.useRef(-1);
  const turnTimerRef = React.useRef<ReturnType<typeof setTimeout> | null>(null);
  const turnFrameRef = React.useRef<number | null>(null);
  const pendingTurnRef = React.useRef<number | null>(null);
  const gestureRef = React.useRef<PageGesture | null>(null);
  const activePointersRef = React.useRef(new Set<number>());
  const pendingPressRef = React.useRef<PendingPagePress | null>(null);
  const onPagePressRef = React.useRef(onPagePress);

  const cancelPagePress = React.useCallback(() => {
    if (pendingPressRef.current) clearTimeout(pendingPressRef.current.timer);
    pendingPressRef.current = null;
    if (gestureRef.current) gestureRef.current.reportPress = false;
  }, []);

  React.useEffect(() => {
    onPagePressRef.current = onPagePress;
    if (!onPagePress) cancelPagePress();
  }, [onPagePress, cancelPagePress]);

  React.useEffect(() => cancelPagePress, [source, displayMode, annotationMode, cancelPagePress]);

  const dpr = typeof window === 'undefined' ? 1 : window.devicePixelRatio || 1;
  // Continuous mode ignores the view's height, so a height change doesn't re-lay it out.
  const fitHeight = isBook ? containerSize.height : 0;
  const pageMetas = React.useMemo(
    () => computePageMetas(pageSizes, containerWidth, fitHeight, displayMode, dpr),
    [pageSizes, containerWidth, fitHeight, displayMode, dpr]
  );
  const pageCount = doc ? pageMetas.length : 0;

  /** Records the reader's page and fires `onPageChanged` once per change. */
  const reportPage = React.useCallback(
    (page: number) => {
      currentPageRef.current = page;
      setCurrentPage(page);
      if (!doc || page === lastReportedPageRef.current) return;
      lastReportedPageRef.current = page;
      onPageChanged?.({
        nativeEvent: {
          page,
          pageCount: doc.numPages,
          pageWidth: pageSizes[page]?.pdfWidth ?? 0,
          pageHeight: pageSizes[page]?.pdfHeight ?? 0,
        },
      });
    },
    [doc, pageSizes, onPageChanged]
  );

  const applyAnnotations = React.useCallback(
    (updater: (prev: Annotation[]) => Annotation[]) => {
      setAnnotations((prev) => {
        const next = updater(prev);
        const json = serializeAnnotations({ version: 1, annotations: next }, { inkPointFormat });
        lastAnnotationsJsonRef.current = json;
        onAnnotationsChanged?.({ nativeEvent: { annotations: json } });
        return next;
      });
    },
    [onAnnotationsChanged, inkPointFormat]
  );

  // ResizeObserver → containerSize
  React.useEffect(() => {
    const el = scrollContainerRef.current;
    if (!el) return;
    const ro = new ResizeObserver((entries) => {
      const rect = entries[0]?.contentRect;
      const width = rect?.width ?? 0;
      const height = rect?.height ?? 0;
      setContainerSize((prev) =>
        prev.width === width && prev.height === height ? prev : { width, height }
      );
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  // Pinch-to-zoom: intercept ctrl+wheel (trackpad pinch) and two-finger touch pinch.
  // Zooms only the PDF content, leaving the rest of the UI at 1×.
  React.useEffect(() => {
    const el = scrollContainerRef.current;
    if (!el) return;

    function applyZoom(newZoom: number, originX: number, originY: number) {
      const clamped = Math.max(MIN_ZOOM, Math.min(MAX_ZOOM, newZoom));
      if (clamped === zoomRef.current) return;
      const ratio = clamped / zoomRef.current;
      // Keep the origin point (pointer/pinch centre) stationary in the viewport.
      const nextScrollLeft = (el!.scrollLeft + originX) * ratio - originX;
      const nextScrollTop = (el!.scrollTop + originY) * ratio - originY;
      zoomRef.current = clamped;
      setZoomLevel(clamped);
      // Apply after React re-renders so the CSS zoom is in effect before we set scroll.
      cancelZoomFrame();
      zoomFrameRef.current = requestAnimationFrame(() => {
        zoomFrameRef.current = null;
        el!.scrollLeft = Math.max(0, nextScrollLeft);
        el!.scrollTop = Math.max(0, nextScrollTop);
      });
    }

    function onWheel(e: WheelEvent) {
      cancelPositionMove();
      if (!e.ctrlKey) return;
      e.preventDefault();
      const rect = el!.getBoundingClientRect();
      const factor = e.deltaY < 0 ? 1.1 : 1 / 1.1;
      applyZoom(zoomRef.current * factor, e.clientX - rect.left, e.clientY - rect.top);
    }

    let pinchStart: { dist: number; zoom: number; midX: number; midY: number } | null = null;

    function getTouchDist(touches: TouchList): number {
      const dx = touches[0]!.clientX - touches[1]!.clientX;
      const dy = touches[0]!.clientY - touches[1]!.clientY;
      return Math.sqrt(dx * dx + dy * dy);
    }

    function onTouchStart(e: TouchEvent) {
      cancelPositionMove();
      if (e.touches.length !== 2) return;
      const rect = el!.getBoundingClientRect();
      pinchStart = {
        dist: getTouchDist(e.touches),
        zoom: zoomRef.current,
        midX: (e.touches[0]!.clientX + e.touches[1]!.clientX) / 2 - rect.left,
        midY: (e.touches[0]!.clientY + e.touches[1]!.clientY) / 2 - rect.top,
      };
    }

    function onTouchMove(e: TouchEvent) {
      if (e.touches.length !== 2 || !pinchStart) return;
      e.preventDefault();
      const dist = getTouchDist(e.touches);
      applyZoom(pinchStart.zoom * (dist / pinchStart.dist), pinchStart.midX, pinchStart.midY);
    }

    function onTouchEnd(e: TouchEvent) {
      if (e.touches.length < 2) pinchStart = null;
    }

    el.addEventListener('wheel', onWheel, { passive: false });
    el.addEventListener('touchstart', onTouchStart, { passive: true });
    el.addEventListener('touchmove', onTouchMove, { passive: false });
    el.addEventListener('touchend', onTouchEnd);
    el.addEventListener('touchcancel', onTouchEnd);
    return () => {
      el.removeEventListener('wheel', onWheel);
      el.removeEventListener('touchstart', onTouchStart);
      el.removeEventListener('touchmove', onTouchMove);
      el.removeEventListener('touchend', onTouchEnd);
      el.removeEventListener('touchcancel', onTouchEnd);
      cancelZoomFrame();
    };
  }, [cancelPositionMove, cancelZoomFrame]);

  // Load the PDF once the view has a size. Page layout is derived from the page sizes, so
  // resizing the view re-lays out the pages without reloading the document, even when it comes
  // back from zero size (e.g. a screen that was display: none in a back stack).
  const hasSize = containerWidth > 0;
  const loadedSourceRef = React.useRef<string | null>(null);
  React.useEffect(() => {
    if (!source || !hasSize || loadedSourceRef.current === source) return;
    let cancelled = false;
    loadingSourceRef.current = source;

    async function load() {
      try {
        const task = pdfjs.getDocument({ url: source, wasmUrl });
        const loadedDoc = await task.promise;
        if (cancelled || loadingSourceRef.current !== source) {
          loadedDoc.loadingTask.destroy();
          return;
        }
        const sizes: PageSize[] = [];
        for (let i = 1; i <= loadedDoc.numPages; i++) {
          const pg = await loadedDoc.getPage(i);
          if (cancelled) {
            pg.cleanup();
            loadedDoc.loadingTask.destroy();
            return;
          }
          const viewport = pg.getViewport({ scale: 1 });
          sizes.push({ pdfWidth: viewport.width, pdfHeight: viewport.height });
          pg.cleanup();
        }
        docRef.current?.loadingTask.destroy();
        docRef.current = loadedDoc;
        loadedSourceRef.current = source;
        currentPageRef.current = 0;
        lastReportedPageRef.current = -1;
        setCurrentPage(0);
        setDoc(loadedDoc);
        setPageSizes(sizes);
        pageContainerRefs.current = new Array(loadedDoc.numPages).fill(null);
      } catch (err) {
        if (!cancelled) {
          onError?.({
            nativeEvent: { message: err instanceof Error ? err.message : String(err) },
          });
        }
      }
    }
    load();
    return () => {
      cancelled = true;
    };
  }, [source, hasSize]); // intentionally omit callbacks — they should not re-trigger a PDF load

  // Continuous mode keeps the events it had in 1.1.4, when a width change reloaded the document:
  // `onLoadComplete` fires again and the page in view is reported afresh. The document now loads
  // once, so those events are replayed here instead. Book mode, and switching mode, fire neither.
  const laidOutRef = React.useRef<{ doc: PDFDocumentProxy | null; width: number }>({
    doc: null,
    width: 0,
  });
  React.useEffect(() => {
    const last = laidOutRef.current;
    laidOutRef.current = { doc, width: containerWidth };
    if (!doc) return;
    if (last.doc !== doc) {
      // The imperative ref can move the document as soon as the host receives this event.
      // Wait until React has committed the page containers and the ref's new handle.
      onLoadComplete?.({ nativeEvent: { pageCount: doc.numPages } });
      return;
    }
    if (isBook || containerWidth <= 0 || containerWidth === last.width) return;
    lastReportedPageRef.current = -1;
    onLoadComplete?.({ nativeEvent: { pageCount: doc.numPages } });
  }, [doc, containerWidth, isBook]); // intentionally omit callbacks — only a resize fires these

  // Sync annotations prop → state (guard round-trips)
  React.useEffect(() => {
    if (annotationsProp === lastAnnotationsJsonRef.current) return;
    lastAnnotationsJsonRef.current = annotationsProp;
    const parsed = parseAnnotationsOrEmpty(annotationsProp);
    setAnnotations(parsed.annotations);
  }, [annotationsProp]);

  // -------------------------------------------------------------------------
  // Book mode turns
  // -------------------------------------------------------------------------

  const clearTurnTimer = React.useCallback(() => {
    if (turnTimerRef.current != null) clearTimeout(turnTimerRef.current);
    turnTimerRef.current = null;
    if (turnFrameRef.current != null) cancelAnimationFrame(turnFrameRef.current);
    turnFrameRef.current = null;
  }, []);

  const resetZoom = React.useCallback(() => {
    cancelZoomFrame();
    if (zoomRef.current === 1) return;
    zoomRef.current = 1;
    setZoomLevel(1);
    const el = scrollContainerRef.current;
    if (el) {
      el.scrollLeft = 0;
      el.scrollTop = 0;
    }
  }, [cancelZoomFrame]);

  /** Shows `page` straight away, with no slide, and reports it. */
  const showBookPage = React.useCallback(
    (page: number) => {
      clearTurnTimer();
      pendingTurnRef.current = null;
      setSlideOffset(0, false);
      reportPage(page);
    },
    [clearTurnTimer, reportPage, setSlideOffset]
  );

  /** Lands a slide that is still running, so a new turn starts from the page it was going to. */
  const finishPendingTurn = React.useCallback(() => {
    const pending = pendingTurnRef.current;
    if (pending != null) showBookPage(pending);
    else clearTurnTimer();
  }, [clearTurnTimer, showBookPage]);

  /** Slides the page back to rest. From rest it nudges towards `direction` first: the bounce. */
  const bounce = React.useCallback(
    (direction: TurnDirection) => {
      clearTurnTimer();
      if (slideOffsetRef.current === 0) {
        setSlideOffset(slideOffsetFor(direction, BOUNCE_PX), true);
        turnTimerRef.current = setTimeout(() => {
          setSlideOffset(0, true);
          turnTimerRef.current = null;
        }, TURN_DURATION_MS / 2);
      } else {
        setSlideOffset(0, true);
      }
    },
    [clearTurnTimer, setSlideOffset]
  );

  /**
   * The one turn path for book mode. Swipes and edge taps call it once the turn policy allows
   * them; hardware keys can call it directly. It resets zoom to fit, slides the page in
   * `direction` (or bounces at either end) and fires `onPageChanged` once the turn lands.
   */
  const turnPage = React.useCallback(
    (direction: TurnDirection) => {
      cancelPositionMove();
      if (!isBook || pageCount === 0) return;
      finishPendingTurn();
      const wasZoomed = zoomRef.current !== 1;
      resetZoom();
      const target = resolveTurn(currentPageRef.current, direction, pageCount);
      if (target == null) {
        bounce(direction);
        return;
      }
      pendingTurnRef.current = target;
      const slideAway = () => {
        turnFrameRef.current = null;
        setSlideOffset(slideOffsetFor(direction, containerWidth), true);
        turnTimerRef.current = setTimeout(() => showBookPage(target), TURN_DURATION_MS);
      };
      if (!wasZoomed) {
        slideAway();
        return;
      }
      // A zoomed page shows on its own, so the strip of neighbours only comes back with this
      // render. Let it paint at rest first, or the slide would jump instead of animating.
      setSlideOffset(0, false);
      turnFrameRef.current = requestAnimationFrame(() => {
        turnFrameRef.current = requestAnimationFrame(slideAway);
      });
    },
    [
      isBook,
      pageCount,
      containerWidth,
      cancelPositionMove,
      finishPendingTurn,
      resetZoom,
      bounce,
      setSlideOffset,
      showBookPage,
    ]
  );

  React.useEffect(() => clearTurnTimer, [clearTurnTimer]);

  // A move targets the layout committed by React, including any newly selected book page or zoom.
  const getPosition = () => {
    const el = scrollContainerRef.current;
    if (!el || !doc || loadedSourceRef.current !== source) return null;
    return readViewPosition(
      el,
      pageContainerRefs.current,
      pageMetas,
      zoomLevel,
      isBook ? currentPage : undefined,
      fitSlideTarget !== null ? slide.offset : 0
    );
  };

  function moveToPoint(options: ShowPointOptions, restoreZoom?: number): Promise<boolean> {
    cancelPositionMove();
    const { page, point, topInset = 0 } = options;
    if (
      !doc ||
      loadedSourceRef.current !== source ||
      !Number.isInteger(page) ||
      !pageMetas[page] ||
      !Number.isFinite(point.x) ||
      !Number.isFinite(point.y) ||
      !Number.isFinite(topInset) ||
      (restoreZoom !== undefined && (!Number.isFinite(restoreZoom) || restoreZoom <= 0))
    ) {
      return Promise.resolve(false);
    }
    cancelZoomFrame();
    return new Promise<boolean>((resolve) => {
      const targetZoom =
        restoreZoom === undefined
          ? zoomRef.current
          : Math.max(MIN_ZOOM, Math.min(MAX_ZOOM, restoreZoom));
      const fitBookSlide =
        isBook &&
        targetZoom === 1 &&
        options.animated === true &&
        page !== currentPageRef.current &&
        !window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
      const move = {
        options: { ...options, point: { ...point } },
        restoreZoom,
        resolve,
        frame: null,
        fitBookSlide,
      };
      pendingPositionMoveRef.current = move;
      setPositionMove(move);
      if (restoreZoom !== undefined) {
        zoomRef.current = targetZoom;
        setZoomLevel(targetZoom);
      }
      if (fitBookSlide) {
        showBookPage(currentPageRef.current);
        setFitSlideTarget(page);
      } else if (isBook) {
        showBookPage(page);
      }
    });
  }

  React.useImperativeHandle(ref, () => ({
    pulseMarker: async (id) => {
      if (!markers.some((marker) => marker.id === id && !!pageMetas[marker.page])) return;
      clearTimeout(pulseTimers.current.get(id));
      setPulsingMarkers((previous) => new Set(previous).add(id));
      pulseTimers.current.set(
        id,
        setTimeout(() => {
          pulseTimers.current.delete(id);
          setPulsingMarkers((previous) => {
            const next = new Set(previous);
            next.delete(id);
            return next;
          });
        }, 1000)
      );
    },
    showPoint: (options) => moveToPoint(options),
    getPosition: async () => {
      cancelPositionMove();
      return getPosition();
    },
    restorePosition: (position, options) =>
      moveToPoint(
        { page: position.page, point: position.point, animated: options?.animated },
        position.zoom
      ),
  }));

  // Source, mode, new page commands and unmount interrupt a running move.
  React.useLayoutEffect(
    () => cancelPositionMove,
    [source, isBook, propPage, doc, cancelPositionMove]
  );
  // A move may wait for a new layout, but a resize during active animation interrupts it.
  React.useLayoutEffect(() => {
    if (pendingPositionMoveRef.current?.frame != null) cancelPositionMove();
  }, [containerSize, cancelPositionMove]);

  React.useLayoutEffect(() => {
    const move = pendingPositionMoveRef.current;
    if (!move || move !== positionMove || move.frame != null) return;
    const el = scrollContainerRef.current;
    const { page, point, topInset = 0, animated = false } = move.options;
    const meta = pageMetas[page];
    const target = pageContainerRefs.current[page];
    if (!el || !target || !meta || el.clientWidth === 0 || el.clientHeight === 0) {
      completePositionMove(false);
      return;
    }
    if (!isCurrentLayout(el, containerSize)) return;
    if (move.fitBookSlide) {
      el.scrollLeft = 0;
      el.scrollTop = 0;
      const direction = page > currentPageRef.current ? 'next' : 'previous';
      const distance = slideOffsetFor(direction, containerSize.width);
      const started = performance.now();
      const animateSlide = (now: number) => {
        if (pendingPositionMoveRef.current !== move) return;
        const fraction = Math.max(0, Math.min(1, (now - started) / TURN_DURATION_MS));
        if (fraction === 1) {
          // Commit the destination page before resolving, as with a non-animated move.
          move.fitBookSlide = false;
          move.frame = null;
          setFitSlideTarget(null);
          showBookPage(page);
          return;
        }
        setSlideOffset(distance * (1 - (1 - fraction) ** 3), false);
        move.frame = requestAnimationFrame(animateSlide);
      };
      move.frame = requestAnimationFrame(animateSlide);
      return;
    }
    const viewRect = el.getBoundingClientRect();
    const pageRect = target.getBoundingClientRect();
    const offset = pdfToCanvas(point.x, point.y, meta.scale * zoomLevel, meta.pdfHeight);
    const x = pageRect.left - viewRect.left - el.clientLeft + offset.x;
    const y = pageRect.top - viewRect.top - el.clientTop + offset.y;
    const startLeft = el.scrollLeft;
    const startTop = el.scrollTop;
    // showPoint pans sideways just enough to expose the point; restoring always aligns it to the left.
    const deltaX = move.restoreZoom !== undefined ? x : x < 0 ? x : Math.max(0, x - el.clientWidth);
    const fitBook = isBook && zoomLevel === 1;
    const endLeft = fitBook ? 0 : clampScroll(startLeft + deltaX, el.scrollWidth, el.clientWidth);
    const endTop = fitBook
      ? 0
      : clampScroll(startTop + y - topInset, el.scrollHeight, el.clientHeight);

    const finish = () => {
      el.scrollLeft = endLeft;
      el.scrollTop = endTop;
      completePositionMove(true);
      if (!isBook) {
        const landed = readViewPosition(el, pageContainerRefs.current, pageMetas, zoomLevel);
        if (landed) reportPage(landed.page);
      }
    };
    if (
      !animated ||
      window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ||
      (startLeft === endLeft && startTop === endTop)
    ) {
      finish();
      return;
    }
    const started = performance.now();
    const animate = (now: number) => {
      if (pendingPositionMoveRef.current !== move) return;
      const fraction = Math.max(0, Math.min(1, (now - started) / TURN_DURATION_MS));
      if (fraction === 1) {
        finish();
        return;
      }
      const eased = 1 - (1 - fraction) ** 3;
      el.scrollLeft = startLeft + eased * (endLeft - startLeft);
      el.scrollTop = startTop + eased * (endTop - startTop);
      move.frame = requestAnimationFrame(animate);
    };
    move.frame = requestAnimationFrame(animate);
  }, [
    positionMove,
    currentPage,
    pageMetas,
    zoomLevel,
    isBook,
    containerSize,
    reportPage,
    completePositionMove,
    showBookPage,
    setSlideOffset,
  ]);

  // Hardware keys and page-turner pedals turn the page in book mode.
  React.useEffect(() => {
    if (!isBook) return;
    function onKeyDown(e: KeyboardEvent) {
      // A modified arrow belongs to the browser or the host app (Alt+Left is Back, Shift selects).
      if (e.altKey || e.ctrlKey || e.metaKey || e.shiftKey) return;
      const direction = keyTurnFor(e.key);
      if (!direction) return;
      // Keys pressed in a text field or an arrow-key control anywhere on the page are its own.
      if (
        ownsArrowKeys(e.target as Element | null) ||
        ownsArrowKeys(document.activeElement) ||
        (e.target as Element | null)?.closest?.('[data-pdf-marker]') ||
        document.activeElement?.closest('[data-pdf-marker]')
      ) {
        return;
      }
      // A view that isn't on screen (hidden, or a screen left mounted in a back stack) keeps out.
      if (!isViewShown(scrollContainerRef.current, containerSize.width, containerSize.height)) {
        return;
      }
      e.preventDefault();
      turnPage(direction);
    }
    document.addEventListener('keydown', onKeyDown);
    return () => document.removeEventListener('keydown', onKeyDown);
  }, [isBook, turnPage, containerSize]);

  // Switching mode keeps the reader's page and starts it at fit.
  React.useLayoutEffect(() => {
    if (!doc) return;
    finishPendingTurn();
    resetZoom();
    if (!isBook) {
      pageContainerRefs.current[currentPageRef.current]?.scrollIntoView({
        behavior: 'instant' as ScrollBehavior,
      });
    }
    // Only a mode switch should move the page; the other dependencies are stable per document.
  }, [isBook]);

  // In book mode, report the page shown when the document opens.
  React.useEffect(() => {
    if (isBook && doc && pageCount > 0) reportPage(currentPageRef.current);
  }, [isBook, doc, pageCount, reportPage]);

  // Go to propPage
  React.useEffect(() => {
    // A precise move issued from onLoadComplete takes precedence over the initial page.
    if (propPage == null || !doc || pendingPositionMoveRef.current) return;
    if (isBook) {
      if (propPage < 0 || propPage >= pageSizes.length) return;
      // `page` is a one-shot command, so acting on it here is the event, not derived state.
      resetZoom();
      // eslint-disable-next-line react-hooks/set-state-in-effect
      showBookPage(propPage);
      return;
    }
    const el = pageContainerRefs.current[propPage];
    el?.scrollIntoView({ behavior: 'instant' as ScrollBehavior });
    // Only a new `page` (or document) is a jump; switching mode keeps the current page instead.
  }, [propPage, doc]);

  // IntersectionObserver → onPageChanged (continuous mode)
  React.useEffect(() => {
    if (isBook || !doc || pageMetas.length === 0) return;
    const els = pageContainerRefs.current.filter(Boolean) as HTMLDivElement[];
    if (els.length === 0) return;
    const io = new IntersectionObserver(
      (entries) => {
        let topPage = -1;
        let topY = Infinity;
        for (const entry of entries) {
          if (entry.isIntersecting) {
            const idx = els.indexOf(entry.target as HTMLDivElement);
            if (idx !== -1 && entry.boundingClientRect.top < topY) {
              topY = entry.boundingClientRect.top;
              topPage = idx;
            }
          }
        }
        if (topPage !== -1) reportPage(topPage);
      },
      { root: scrollContainerRef.current, threshold: 0.1 }
    );
    for (const el of els) io.observe(el);
    return () => io.disconnect();
  }, [isBook, doc, pageMetas, reportPage]);

  // -------------------------------------------------------------------------
  // Pointer gestures: page presses, book swipes and edge taps
  // -------------------------------------------------------------------------

  function cancelPointerGesture() {
    if (pendingPressRef.current?.waitingForSecondUp) flushPendingPagePress();
    const gesture = gestureRef.current;
    gestureRef.current = null;
    if (gesture?.kind === 'turn' && slideOffsetRef.current !== 0 && turnTimerRef.current == null) {
      setSlideOffset(0, true);
    }
  }

  function handleMarkerPointerDown(e: React.PointerEvent<HTMLDivElement>) {
    cancelPositionMove();
    if (!e.isPrimary) {
      const markerGesture = markerGestureRef.current;
      if (markerGesture && markerGesture.pointerId !== e.pointerId) {
        markerGestureRef.current = null;
        setMarkerPreview(null);
      }
      return;
    }
    if (e.button !== 0) return;
    let nearest: Marker | null = null;
    let distance = Infinity;
    for (const marker of markers) {
      if (
        (!marker.pressable && !marker.movable) ||
        (isBook && marker.page !== currentPageRef.current)
      )
        continue;
      const page = pageMetas[marker.page];
      const rect = pageContainerRefs.current[marker.page]?.getBoundingClientRect();
      if (!page || !rect) continue;
      const hit = markerHitDistance(marker, page, rect, e.clientX, e.clientY);
      if (hit < distance) {
        distance = hit;
        nearest = marker;
      }
    }
    if (!nearest) return;
    markerGestureRef.current = {
      marker: nearest,
      pointerId: e.pointerId,
      startX: e.clientX,
      startY: e.clientY,
      startedAt: e.timeStamp,
      moved: false,
    };
    if (!nearest.movable) return;
    if (nearest.pressable) {
      e.stopPropagation();
      cancelPointerGesture();
    } else if (annotationMode !== 'none') {
      // The page's deferred annotation handler captures its canvas instead.
      return;
    }
    try {
      e.currentTarget.setPointerCapture(e.pointerId);
    } catch {
      // Synthetic pointer events may not have a captured pointer.
    }
  }

  function markerDragPoint(gesture: MarkerGesture, e: React.PointerEvent<HTMLDivElement>) {
    const page = pageMetas[gesture.marker.page];
    const rect = pageContainerRefs.current[gesture.marker.page]?.getBoundingClientRect();
    if (!page || !rect || rect.width <= 0 || rect.height <= 0) return gesture.marker.point;
    return clampMarkerPoint(
      {
        x: gesture.marker.point.x + ((e.clientX - gesture.startX) * page.pdfWidth) / rect.width,
        y: gesture.marker.point.y - ((e.clientY - gesture.startY) * page.pdfHeight) / rect.height,
      },
      page
    );
  }

  function handleMarkerPointerMove(e: React.PointerEvent<HTMLDivElement>) {
    const gesture = markerGestureRef.current;
    if (!gesture || gesture.pointerId !== e.pointerId) return;
    if (Math.hypot(e.clientX - gesture.startX, e.clientY - gesture.startY) >= TAP_SLOP_PX)
      gesture.moved = true;
    if (!gesture.marker.movable) return;
    e.stopPropagation();
    if (gesture.moved) cancelPointerGesture();
    if (gesture.moved)
      setMarkerPreview({ id: gesture.marker.id, point: markerDragPoint(gesture, e) });
  }

  function handleMarkerPointerUp(e: React.PointerEvent<HTMLDivElement>) {
    const gesture = markerGestureRef.current;
    if (!gesture || gesture.pointerId !== e.pointerId) return;
    const { marker } = gesture;
    gesture.moved ||=
      Math.hypot(e.clientX - gesture.startX, e.clientY - gesture.startY) >= TAP_SLOP_PX;
    if ((gesture.moved && !marker.movable) || (!gesture.moved && !marker.pressable)) return;
    markerGestureRef.current = null;
    setMarkerPreview(null);
    e.stopPropagation();
    activePointersRef.current.delete(e.pointerId);
    cancelPointerGesture();
    if (gesture.moved) {
      const point = markerDragPoint(gesture, e);
      setMarkers((previous) =>
        previous.map((entry) => (entry.id === marker.id ? { ...entry, point } : entry))
      );
      onMarkerMoved?.({ nativeEvent: { id: marker.id, page: marker.page, point } });
    } else if (marker.pressable && e.timeStamp - gesture.startedAt < MAX_PRESS_DURATION_MS) {
      onMarkerPress?.({ nativeEvent: { id: marker.id } });
    }
  }

  function handleMarkerPointerCancel(e: React.PointerEvent<HTMLDivElement>) {
    if (markerGestureRef.current?.pointerId !== e.pointerId) return;
    markerGestureRef.current = null;
    setMarkerPreview(null);
  }

  function handlePointerDown(e: React.PointerEvent<HTMLDivElement>) {
    if (!isBook && !onPagePress) return;
    activePointersRef.current.add(e.pointerId);
    if (activePointersRef.current.size > 1) {
      // A second finger means a pinch, never a turn.
      cancelPointerGesture();
      return;
    }
    if (e.button !== 0 || annotationMode !== 'none') return;
    const kind = !isBook
      ? 'press'
      : canGestureTurn(annotationMode, zoomRef.current)
        ? 'turn'
        : 'pan';
    if (kind === 'turn') finishPendingTurn();
    if (onPagePress && e.isPrimary) checkSecondTap(e);
    gestureRef.current = {
      startedAt: e.timeStamp,
      reportPress: !!onPagePress && e.isPrimary,
      startX: e.clientX,
      startY: e.clientY,
      lastX: e.clientX,
      lastY: e.clientY,
      kind,
      moved: false,
      samples: [{ x: e.clientX, t: e.timeStamp }],
    };
    if (!isBook) return;
    try {
      e.currentTarget.setPointerCapture(e.pointerId);
    } catch {
      // The pointer may already be gone (e.g. a synthetic event); the drag still works without capture.
    }
  }

  function handlePointerMove(e: React.PointerEvent<HTMLDivElement>) {
    const gesture = gestureRef.current;
    if (!gesture) return;
    const dx = e.clientX - gesture.startX;
    const dy = e.clientY - gesture.startY;
    if (!gesture.moved && Math.hypot(dx, dy) >= TAP_SLOP_PX) {
      gesture.moved = true;
      if (pendingPressRef.current?.waitingForSecondUp) flushPendingPagePress();
    }
    if (gesture.kind === 'pan') {
      const el = scrollContainerRef.current;
      if (el) {
        el.scrollLeft -= e.clientX - gesture.lastX;
        el.scrollTop -= e.clientY - gesture.lastY;
      }
    } else if (gesture.kind === 'turn' && gesture.moved) {
      // Past either end the page follows the finger only part of the way.
      const blocked = resolveTurn(currentPageRef.current, dx < 0 ? 'next' : 'previous', pageCount);
      setSlideOffset(blocked == null ? dx * EDGE_RESISTANCE : dx, false);
    }
    gesture.lastX = e.clientX;
    gesture.lastY = e.clientY;
    gesture.samples.push({ x: e.clientX, t: e.timeStamp });
    if (gesture.samples.length > 20) gesture.samples.shift();
  }

  function reportPagePress(e: React.PointerEvent<HTMLDivElement>, gesture: PageGesture) {
    if (!onPagePress || !gesture.reportPress || annotationMode !== 'none') return false;
    if (e.timeStamp - gesture.startedAt >= MAX_PRESS_DURATION_MS) return false;
    if (Math.hypot(e.clientX - gesture.startX, e.clientY - gesture.startY) >= TAP_SLOP_PX)
      return false;
    const pages = isBook ? [currentPageRef.current] : pageMetas.keys();
    for (const page of pages) {
      const rect = pageContainerRefs.current[page]?.getBoundingClientRect();
      if (!rect || rect.width <= 0 || rect.height <= 0) continue;
      if (
        !containsPoint(rect, e.clientX, e.clientY) ||
        !containsPoint(rect, gesture.startX, gesture.startY)
      )
        continue;
      const meta = pageMetas[page]!;
      // DOM measurements include zoom and scrolling, while PDF.js supplies visible page dimensions
      // after rotation and cropping. Normalize the tap to that displayed rectangle.
      const point = {
        x: ((e.clientX - rect.left) * meta.pdfWidth) / rect.width,
        y: ((rect.bottom - e.clientY) * meta.pdfHeight) / rect.height,
      };
      queuePagePress(page, point, e);
      return true;
    }
    return false;
  }

  function flushPendingPagePress() {
    const pending = pendingPressRef.current;
    if (!pending) return;
    clearTimeout(pending.timer);
    pendingPressRef.current = null;
    onPagePressRef.current?.({ nativeEvent: { page: pending.page, point: pending.point } });
  }

  // A second touch must begin within the double-tap interval. Hold the first report until
  // that touch becomes a tap, drag or long press, even if its release falls after the interval.
  function checkSecondTap(e: React.PointerEvent<HTMLDivElement>) {
    const pending = pendingPressRef.current;
    if (!pending) return;
    const rect = pageContainerRefs.current[pending.page]?.getBoundingClientRect();
    if (
      (!isBook || currentPageRef.current === pending.page) &&
      rect &&
      containsPoint(rect, e.clientX, e.clientY) &&
      e.timeStamp - pending.timeStamp <= DOUBLE_TAP_INTERVAL_MS &&
      Math.hypot(e.clientX - pending.clientX, e.clientY - pending.clientY) <= DOUBLE_TAP_SLOP_PX
    ) {
      clearTimeout(pending.timer);
      pending.waitingForSecondUp = true;
      pending.timer = setTimeout(flushPendingPagePress, MAX_PRESS_DURATION_MS);
    } else {
      flushPendingPagePress();
    }
  }

  // Delay reporting a press until we know it wasn't the first half of a double-tap. This
  // observes the gesture without delaying book-mode turns or affecting scrolling and zoom.
  function queuePagePress(
    page: number,
    point: AnnotationPoint,
    e: React.PointerEvent<HTMLDivElement>
  ) {
    const pending = pendingPressRef.current;
    if (pending?.waitingForSecondUp && pending.page === page) {
      clearTimeout(pending.timer);
      pendingPressRef.current = null;
      return;
    }
    flushPendingPagePress();
    pendingPressRef.current = {
      page,
      point,
      clientX: e.clientX,
      clientY: e.clientY,
      timeStamp: e.timeStamp,
      waitingForSecondUp: false,
      timer: setTimeout(flushPendingPagePress, DOUBLE_TAP_INTERVAL_MS),
    };
  }

  function handlePointerUp(e: React.PointerEvent<HTMLDivElement>) {
    if (markerGestureRef.current?.pointerId === e.pointerId) markerGestureRef.current = null;
    activePointersRef.current.delete(e.pointerId);
    const gesture = gestureRef.current;
    gestureRef.current = null;
    if (!gesture) return;
    const dx = e.clientX - gesture.startX;
    const dy = e.clientY - gesture.startY;
    if (!gesture.moved) {
      if (gesture.kind === 'turn' && edgeTapsTurnPages) {
        const rect = e.currentTarget.getBoundingClientRect();
        const direction = classifyTap(e.clientX - rect.left, containerWidth);
        if (direction) {
          if (pendingPressRef.current?.waitingForSecondUp) flushPendingPagePress();
          turnPage(direction);
          return;
        }
      }
      if (!reportPagePress(e, gesture) && pendingPressRef.current?.waitingForSecondUp) {
        flushPendingPagePress();
      }
      return;
    }
    if (gesture.kind !== 'turn') return;
    gesture.samples.push({ x: e.clientX, t: e.timeStamp });
    const direction = classifySwipe(dx, dy, containerWidth, releaseVelocityX(gesture.samples));
    if (direction) turnPage(direction);
    else if (slideOffsetRef.current !== 0) setSlideOffset(0, true);
  }

  function handlePointerCancel(e: React.PointerEvent<HTMLDivElement>) {
    handleMarkerPointerCancel(e);
    activePointersRef.current.delete(e.pointerId);
    cancelPointerGesture();
  }

  const handleAnnotationAdded = React.useCallback(
    (annotation: Annotation) => {
      applyAnnotations((prev) => [...prev, annotation]);
    },
    [applyAnnotations]
  );

  const handleAnnotationRemoved = React.useCallback(
    (id: string) => {
      applyAnnotations((prev) => prev.filter((a) => a.id !== id));
    },
    [applyAnnotations]
  );

  const handleAnnotationUpdated = React.useCallback(
    (annotation: Annotation) => {
      applyAnnotations((prev) =>
        prev.map((existing) => (existing.id === annotation.id ? annotation : existing))
      );
    },
    [applyAnnotations]
  );

  const handleTextInputRequested = React.useCallback(
    async (request: TextInputRequest, annotation: TextAnnotation | null) => {
      const text = onTextInputRequested
        ? await onTextInputRequested(request)
        : window.prompt(
            request.mode === 'edit' ? 'Edit annotation text:' : 'Enter annotation text:',
            request.currentText ?? ''
          );
      if (!text) return;
      const fontSize = annotation?.fontSize ?? 16;
      const width = text.length * fontSize * 0.6;
      const height = fontSize * 1.5;

      if (annotation) {
        const bounds = {
          x: annotation.bounds.x,
          y: annotation.bounds.y + annotation.bounds.height - height,
          width,
          height,
        };
        applyAnnotations((prev) =>
          prev.map((existing) =>
            existing.id === annotation.id ? { ...annotation, bounds, contents: text } : existing
          )
        );
        return;
      }

      handleAnnotationAdded({
        id: newAnnotationId(),
        type: 'text',
        page: request.page,
        color: annotationColor,
        bounds: {
          x: request.point.x,
          y: request.point.y,
          width,
          height,
        },
        contents: text,
        fontSize,
        fontFamily: annotationFontFamily,
        createdAt: Date.now(),
      });
    },
    [
      annotationColor,
      annotationFontFamily,
      applyAnnotations,
      handleAnnotationAdded,
      onTextInputRequested,
    ]
  );

  const styleObj = style as React.CSSProperties | undefined;

  const pageViewProps = {
    markers: markerPreview
      ? markers.map((marker) =>
          marker.id === markerPreview.id ? { ...marker, point: markerPreview.point } : marker
        )
      : markers,
    pulsingMarkers,
    onMarkerPress: (id: string) => onMarkerPress?.({ nativeEvent: { id } }),
    markerGesture: (pointerId: number) =>
      markerGestureRef.current?.pointerId === pointerId ? markerGestureRef.current : null,
    annotations,
    readOnlyAnnotations,
    readOnlyAnnotationsOpacity: Number.isNaN(readOnlyAnnotationsOpacity)
      ? 1
      : Math.max(0, Math.min(1, readOnlyAnnotationsOpacity)),
    annotationMode,
    annotationColor,
    darkPages,
    annotationLineWidth,
    stampText,
    stampSize,
    zoomLevel,
    onAnnotationAdded: handleAnnotationAdded,
    onAnnotationRemoved: handleAnnotationRemoved,
    onAnnotationUpdated: handleAnnotationUpdated,
    onTextInputRequested: handleTextInputRequested,
  };

  const { width, height } = containerSize;
  const zoomed = zoomLevel > 1;
  // Book mode: one slot per page, each the size of the view with the page centred in it. At fit,
  // the current page sits between its neighbours on a strip that slides sideways. Zoomed in,
  // only the current page is shown, and the view scrolls over it.
  const slotStyle: React.CSSProperties = {
    width,
    height,
    flex: 'none',
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'center',
  };
  const bookSlots = zoomed
    ? [currentPage]
    : [
        fitSlideTarget !== null && fitSlideTarget < currentPage ? fitSlideTarget : currentPage - 1,
        currentPage,
        fitSlideTarget !== null && fitSlideTarget > currentPage ? fitSlideTarget : currentPage + 1,
      ];

  // The root element stays the same across modes, so the size and zoom listeners stay attached.
  return (
    <div
      ref={scrollContainerRef}
      data-display-mode={displayMode}
      data-page={isBook ? currentPage : undefined}
      style={{
        backgroundColor,
        height: '100%',
        ...(isBook
          ? { overflow: zoomed ? 'auto' : 'hidden', touchAction: 'none', userSelect: 'none' }
          : { overflowY: 'scroll', overflowX: 'auto' }),
        ...styleObj,
      }}
      onPointerDownCapture={handleMarkerPointerDown}
      onPointerMoveCapture={handleMarkerPointerMove}
      onPointerUpCapture={handleMarkerPointerUp}
      onPointerCancelCapture={handleMarkerPointerCancel}
      onLostPointerCapture={handleMarkerPointerCancel}
      onPointerDown={handlePointerDown}
      onPointerMove={handlePointerMove}
      onPointerUp={handlePointerUp}
      onPointerCancel={handlePointerCancel}
      onPointerLeave={!isBook ? handlePointerCancel : undefined}
    >
      <div style={{ zoom: zoomLevel }}>
        {isBook ? (
          <div
            style={{
              display: 'flex',
              width: width * bookSlots.length,
              transform: zoomed ? undefined : `translateX(${slide.offset - width}px)`,
              transition: slide.animated ? `transform ${TURN_DURATION_MS}ms ease-out` : 'none',
            }}
          >
            {bookSlots.map((i) => (
              <div
                key={i}
                style={slotStyle}
                aria-hidden={i === currentPage ? undefined : true}
                data-book-slot={i}
              >
                {doc && pageMetas[i] && (
                  <PageView
                    {...pageViewProps}
                    doc={doc}
                    pageIndex={i}
                    markerKeyboardEnabled={i === currentPage}
                    meta={pageMetas[i]}
                    containerRef={(el) => {
                      pageContainerRefs.current[i] = el;
                    }}
                  />
                )}
              </div>
            ))}
          </div>
        ) : (
          doc &&
          pageMetas.map((meta, i) => (
            <React.Fragment key={i}>
              <PageView
                {...pageViewProps}
                doc={doc}
                pageIndex={i}
                markerKeyboardEnabled
                meta={meta}
                containerRef={(el) => {
                  pageContainerRefs.current[i] = el;
                }}
              />
              {i < pageMetas.length - 1 && <div style={{ height: 8 }} aria-hidden />}
            </React.Fragment>
          ))
        )}
      </div>
      {markers.length > 0 && <style>{markerPulseStyles}</style>}
    </div>
  );
}
