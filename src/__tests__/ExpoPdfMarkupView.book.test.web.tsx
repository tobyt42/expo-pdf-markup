import * as pdfjs from 'pdfjs-dist';
import { act, createRef, type ReactNode } from 'react';

import arrayFormSet from '../../fixtures/annotations-v1-array.json';
import objectFormSet from '../../fixtures/annotations-v1.json';
import type {
  Annotation,
  ExpoPdfMarkupViewProps,
  ExpoPdfMarkupViewRef,
} from '../ExpoPdfMarkup.types';
import ExpoPdfMarkupView from '../ExpoPdfMarkupView.web';

// The repo has no @types/react-dom, so type the small part of react-dom/client used here.
type Root = { render(element: ReactNode): void; unmount(): void };
const { createRoot } = require('react-dom/client') as { createRoot(el: Element): Root };

// These cases drive the real DOM, so they only run in the jsdom (Web) project.
const describeDom = typeof document === 'undefined' ? describe.skip : describe;

const VIEW_WIDTH = 400;
const VIEW_HEIGHT = 600;

// ---------------------------------------------------------------------------
// DOM stand-ins for what jsdom lacks
// ---------------------------------------------------------------------------

const resizeObservers = new Set<FakeResizeObserver>();

class FakeResizeObserver {
  private targets: Element[] = [];
  constructor(private readonly callback: ResizeObserverCallback) {
    resizeObservers.add(this);
  }
  observe(target: Element) {
    this.targets.push(target);
    this.fire(VIEW_WIDTH, VIEW_HEIGHT);
  }
  unobserve() {}
  disconnect() {
    resizeObservers.delete(this);
  }
  fire(width: number, height: number) {
    const entries = this.targets.map(
      (target) => ({ target, contentRect: { width, height } }) as unknown as ResizeObserverEntry
    );
    this.callback(entries, this as unknown as ResizeObserver);
  }
}

const intersectionObservers = new Set<FakeIntersectionObserver>();

class FakeIntersectionObserver {
  constructor(private readonly callback: IntersectionObserverCallback) {
    intersectionObservers.add(this);
  }
  observe() {}
  unobserve() {}
  disconnect() {
    intersectionObservers.delete(this);
  }
  takeRecords() {
    return [];
  }
  /** Reports `target` as the topmost visible page. */
  show(target: Element) {
    const entry = { target, isIntersecting: true, boundingClientRect: { top: 0 } };
    this.callback([entry as unknown as IntersectionObserverEntry], this as never);
  }
}

/** Simulates the reader scrolling continuous mode until `page` is at the top. */
function scrollContinuousTo(page: number) {
  const target = view().querySelector(`[data-pdf-page="${page}"]`)!;
  act(() => {
    for (const observer of intersectionObservers) observer.show(target);
  });
}

function setPageCount(numPages: number, width = 612, height = 792) {
  const page = {
    getViewport: jest.fn().mockReturnValue({ width, height }),
    render: jest.fn().mockReturnValue({ promise: Promise.resolve(), cancel: jest.fn() }),
    cleanup: jest.fn(),
  };
  const doc = {
    numPages,
    getPage: jest.fn().mockResolvedValue(page),
    loadingTask: { destroy: jest.fn() },
  };
  (pdfjs.getDocument as jest.Mock).mockReturnValue({ promise: Promise.resolve(doc) });
  return doc;
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

let container: HTMLDivElement;
let root: Root;

async function flush() {
  await act(async () => {
    for (let i = 0; i < 10; i++) await Promise.resolve();
  });
}

async function render(props: Partial<ExpoPdfMarkupViewProps>) {
  await act(async () => {
    root.render(<ExpoPdfMarkupView source="test.pdf" {...props} />);
  });
  await flush();
}

function view(): HTMLElement {
  return container.firstElementChild as HTMLElement;
}

/** jsdom does not lay out pages. Supply the measured rectangle a browser would give the view. */
function mockPageBounds(
  pageIndex: number,
  left: number,
  top: number,
  width: number,
  height: number
) {
  const page = view().querySelector(`[data-pdf-page="${pageIndex}"]`) as HTMLElement;
  jest.spyOn(page, 'getBoundingClientRect').mockReturnValue({
    left,
    top,
    right: left + width,
    bottom: top + height,
    width,
    height,
  } as DOMRect);
  return page;
}

function pointer(type: string, x: number, y: number, target: Element = view(), pointerId = 1) {
  const event = new MouseEvent(type, { bubbles: true, cancelable: true, clientX: x, clientY: y });
  Object.assign(event, { pointerId, pointerType: 'touch', isPrimary: pointerId === 1 });
  // jsdom stamps events with the real clock; follow the fake one so a drag's speed is controlled.
  Object.defineProperty(event, 'timeStamp', { value: Date.now() });
  act(() => {
    target.dispatchEvent(event);
  });
}

function finishAnimations() {
  act(() => {
    jest.advanceTimersByTime(1000);
  });
}

function drag(fromX: number, toX: number, y = VIEW_HEIGHT / 2, target: Element = view()) {
  pointer('pointerdown', fromX, y, target);
  const steps = 5;
  for (let i = 1; i <= steps; i++) {
    pointer('pointermove', fromX + ((toX - fromX) * i) / steps, y, target);
  }
  pointer('pointerup', toX, y, target);
}

/** A horizontal drag that takes `durationMs` from press to release, so it has a speed. */
function timedSwipe(fromX: number, toX: number, durationMs: number) {
  const y = VIEW_HEIGHT / 2;
  const steps = 5;
  pointer('pointerdown', fromX, y);
  for (let i = 1; i <= steps; i++) {
    act(() => {
      jest.advanceTimersByTime(durationMs / steps);
    });
    pointer('pointermove', fromX + ((toX - fromX) * i) / steps, y);
  }
  pointer('pointerup', toX, y);
  finishAnimations();
}

function swipe(fromX: number, toX: number, y = VIEW_HEIGHT / 2) {
  drag(fromX, toX, y);
  finishAnimations();
}

function tap(x: number, y = VIEW_HEIGHT / 2, target: Element = view()) {
  pointer('pointerdown', x, y, target);
  pointer('pointerup', x, y, target);
  finishAnimations();
}

function shownPage(): number {
  return Number(view().getAttribute('data-page'));
}

function visiblePages(): number[] {
  return Array.from(view().querySelectorAll('[data-book-slot]'))
    .filter((slot) => !slot.hasAttribute('aria-hidden'))
    .map((slot) => Number(slot.getAttribute('data-book-slot')));
}

function pageStrip(): HTMLElement {
  return view().firstElementChild!.firstElementChild as HTMLElement;
}

function resize(width: number, height: number) {
  act(() => {
    for (const observer of resizeObservers) observer.fire(width, height);
  });
}

function zoomIn() {
  for (let i = 0; i < 10; i++) {
    act(() => {
      view().dispatchEvent(
        new WheelEvent('wheel', { bubbles: true, cancelable: true, ctrlKey: true, deltaY: -100 })
      );
    });
  }
  finishAnimations();
}

function emitted(onAnnotationsChanged: jest.Mock): Annotation[] {
  return JSON.parse(onAnnotationsChanged.mock.calls.at(-1)![0].nativeEvent.annotations).annotations;
}

function reportedPages(onPageChanged: jest.Mock): number[] {
  return onPageChanged.mock.calls.map((call) => call[0].nativeEvent.page);
}

/** Presses `key` the way a keyboard or page-turner pedal does, at `target` (the page by default). */
function press(key: string, target: Element = document.body, init: KeyboardEventInit = {}) {
  const event = new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...init });
  act(() => {
    target.dispatchEvent(event);
  });
  finishAnimations();
  return event;
}

/** jsdom does not lay out the document. Supply client rectangles and scroll extents using
 * the rendered page sizes, slot placement and zoom, as the browser would. */
function installPositionGeometry() {
  const el = view();
  let viewWidth = VIEW_WIDTH;
  let viewHeight = VIEW_HEIGHT;
  const zoom = () => Number((el.firstElementChild as HTMLElement).style.zoom || 1);
  const pages = () => Array.from(el.querySelectorAll<HTMLElement>('[data-pdf-page]'));
  const book = () => el.dataset.displayMode === 'book';
  const pageHeight = (page: HTMLElement) => parseFloat(page.style.height);
  const rectangle = (left: number, top: number, width: number, height: number) =>
    ({ left, top, width, height, right: left + width, bottom: top + height }) as DOMRect;
  Object.defineProperties(el, {
    clientWidth: { get: () => viewWidth },
    clientHeight: { get: () => viewHeight },
    scrollWidth: { get: () => viewWidth * zoom() },
    scrollHeight: {
      get: () =>
        (book() ? viewHeight : pages().reduce((sum, p) => sum + pageHeight(p) + 8, -8)) * zoom(),
    },
  });
  const original = HTMLElement.prototype.getBoundingClientRect;
  jest.spyOn(HTMLElement.prototype, 'getBoundingClientRect').mockImplementation(function (
    this: HTMLElement
  ) {
    if (this === el) return rectangle(0, 0, viewWidth, viewHeight);
    if (!this.hasAttribute('data-pdf-page')) return original.call(this);
    const width = parseFloat(this.style.width);
    const height = pageHeight(this);
    const pageIndex = Number(this.dataset.pdfPage);
    const slot = this.closest<HTMLElement>('[data-book-slot]');
    const strip = slot?.parentElement;
    const slotIndex = strip && slot ? Array.from(strip.children).indexOf(slot) : 0;
    const translate = parseFloat(strip?.style.transform.match(/translateX\(([-.\d]+)/)?.[1] ?? '0');
    const x = book() ? slotIndex * viewWidth + translate + (viewWidth - width) / 2 : 0;
    const y = book()
      ? (viewHeight - height) / 2
      : pages()
          .filter((p) => Number(p.dataset.pdfPage) < pageIndex)
          .reduce((sum, p) => sum + pageHeight(p) + 8, 0);
    return rectangle(
      x * zoom() - el.scrollLeft,
      y * zoom() - el.scrollTop,
      width * zoom(),
      height * zoom()
    );
  });
  return (width: number, height: number, reportSize = true) => {
    viewWidth = width;
    viewHeight = height;
    if (reportSize) resize(width, height);
  };
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describeDom('ExpoPdfMarkupView (web) book mode', () => {
  beforeEach(() => {
    Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
    jest.useFakeTimers({ doNotFake: ['queueMicrotask', 'nextTick'] });
    resizeObservers.clear();
    intersectionObservers.clear();
    Object.assign(globalThis, {
      ResizeObserver: FakeResizeObserver,
      IntersectionObserver: FakeIntersectionObserver,
      DOMRect: class {
        constructor(
          public x = 0,
          public y = 0,
          public width = 0,
          public height = 0
        ) {}
      },
    });
    HTMLCanvasElement.prototype.getContext = jest.fn().mockReturnValue(null);
    Element.prototype.setPointerCapture = jest.fn();
    Element.prototype.scrollIntoView = jest.fn();
    setPageCount(5);
    container = document.createElement('div');
    document.body.appendChild(container);
    root = createRoot(container);
  });

  afterEach(() => {
    act(() => root.unmount());
    container.remove();
    jest.restoreAllMocks();
    jest.useRealTimers();
  });

  it('presses an edge marker at fit without turning the page, then turns beside it', async () => {
    setPageCount(3, 400, 600);
    const onMarkerPress = jest.fn();
    const onPagePress = jest.fn();
    await render({
      displayMode: 'book',
      markers: JSON.stringify({
        version: 1,
        markers: [
          {
            id: 'edge',
            page: 0,
            point: { x: 360, y: 300 },
            color: '#333333',
            size: 12,
            pressable: true,
            accessibilityLabel: 'Next location',
          },
        ],
      }),
      onMarkerPress,
      onPagePress,
    });
    installPositionGeometry();
    // Outside the drawn circle but within 22 view points of its centre.
    tap(380, 300);
    expect(onMarkerPress).toHaveBeenCalledWith({ nativeEvent: { id: 'edge' } });
    expect(onPagePress).not.toHaveBeenCalled();
    expect(shownPage()).toBe(0);
    tap(380, 340);
    expect(shownPage()).toBe(1);
    expect(onMarkerPress).toHaveBeenCalledTimes(1);
  });

  it('renders valid markers in reading order above both annotation layers and activates by keyboard', async () => {
    setPageCount(2, 400, 600);
    const onMarkerPress = jest.fn();
    const mark = (id: string, page: number, x: number, y: number) => ({
      id,
      page,
      point: { x, y },
      color: '#333333',
      pressable: true,
      accessibilityLabel: id,
    });
    const props = {
      displayMode: 'book' as const,
      markers: JSON.stringify({
        version: 1,
        markers: [
          mark('bottom', 0, 40, 100),
          mark('top-right', 0, 300, 500),
          mark('top-left', 0, 50, 500),
          mark('top-left', 0, 70, 500),
          mark('next', 1, 200, 300),
          mark('missing-page', 999, 1, 1),
          { id: 'missing-point', page: 0, color: '#fff' },
        ],
      }),
      onMarkerPress,
      readOnlyAnnotations: JSON.stringify(objectFormSet),
    };
    await render(props);
    installPositionGeometry();
    const page = view().querySelector('[data-pdf-page="0"]')!;
    const buttons = Array.from(page.querySelectorAll('button'));
    expect(buttons.map((button) => button.getAttribute('aria-label'))).toEqual([
      'top-left',
      'top-right',
      'bottom',
    ]);
    expect(page.lastElementChild!.contains(buttons[0]!)).toBe(true);
    expect(view().querySelector('[aria-label="missing-point"]')).toBeNull();
    expect(view().querySelector('[aria-label="missing-page"]')).toBeNull();
    expect(view().querySelector<HTMLButtonElement>('[aria-label="next"]')!.tabIndex).toBe(-1);
    tap(91, 100); // The last duplicate is at x=70; the earlier x=50 would miss.
    expect(onMarkerPress).toHaveBeenLastCalledWith({ nativeEvent: { id: 'top-left' } });
    buttons[0]!.focus();
    press('Enter', buttons[0]);
    expect(onMarkerPress).toHaveBeenLastCalledWith({ nativeEvent: { id: 'top-left' } });
    press('ArrowRight', buttons[0]);
    expect(shownPage()).toBe(0);
    await render({ ...props, markers: '{bad json' });
    expect(view().querySelector('button')).toBeNull();
  });

  it('does not send a pressed marker to the ink tool, but sends a drag from it to that tool', async () => {
    setPageCount(2, 400, 600);
    const onMarkerPress = jest.fn();
    const onAnnotationsChanged = jest.fn();
    await render({
      annotationMode: 'ink',
      markers: JSON.stringify({
        version: 1,
        markers: [
          {
            id: 'target',
            page: 0,
            point: { x: 100, y: 300 },
            color: '#333333',
            pressable: true,
            accessibilityLabel: 'Target',
          },
        ],
      }),
      onMarkerPress,
      onAnnotationsChanged,
    });
    installPositionGeometry();
    const canvas = view().querySelector('[data-pdf-page="0"] [data-pdf-layer="annotations"]')!;
    tap(100, 300, canvas);
    expect(onMarkerPress).toHaveBeenCalledTimes(1);
    expect(onAnnotationsChanged).not.toHaveBeenCalled();
    // Moving a different pointer without first starting an ink stroke must not draw anything.
    pointer('pointermove', 150, 300, canvas);
    pointer('pointerup', 150, 300, canvas);
    expect(onAnnotationsChanged).not.toHaveBeenCalled();
    drag(100, 180, 300, canvas);
    expect(onMarkerPress).toHaveBeenCalledTimes(1);
    const annotations = JSON.parse(
      onAnnotationsChanged.mock.calls[0]![0].nativeEvent.annotations
    ).annotations;
    expect(annotations).toEqual([
      expect.objectContaining({
        type: 'ink',
        paths: [expect.arrayContaining([{ x: 100, y: 300 }])],
      }),
    ]);
  });

  it('presses the nearest overlapping marker at minimum zoom and on its label', async () => {
    setPageCount(2, 2000, 3000);
    const onMarkerPress = jest.fn();
    const marker = { page: 0, color: '#333', size: 28, pressable: true };
    await render({
      markers: JSON.stringify({
        version: 1,
        markers: [
          { ...marker, id: 'a', point: { x: 500, y: 1500 }, accessibilityLabel: 'A' },
          { ...marker, id: 'b', point: { x: 600, y: 1500 }, accessibilityLabel: 'B' },
          {
            ...marker,
            id: 'labelled',
            point: { x: 1000, y: 1000 },
            size: 100,
            label: 'Destination',
            accessibilityLabel: 'Labelled',
          },
        ],
      }),
      onMarkerPress,
    });
    installPositionGeometry();
    // Both 44px targets overlap although each circle measures only 5.6px at fit.
    tap(113, 300);
    expect(onMarkerPress).toHaveBeenLastCalledWith({ nativeEvent: { id: 'b' } });
    tap(91, 300);
    expect(onMarkerPress).toHaveBeenLastCalledWith({ nativeEvent: { id: 'a' } });
    tap(255, 400);
    expect(onMarkerPress).toHaveBeenLastCalledWith({ nativeEvent: { id: 'labelled' } });
  });

  it('passes a stationary movable-only marker tap to edge navigation and the eraser', async () => {
    setPageCount(2, 400, 600);
    const onMarkerMoved = jest.fn();
    const onMarkerPress = jest.fn();
    const onAnnotationsChanged = jest.fn();
    const markers = JSON.stringify({
      version: 1,
      markers: [{ id: 'move', page: 0, point: { x: 360, y: 300 }, color: '#333', movable: true }],
    });
    const props = { markers, onMarkerMoved, onMarkerPress, onAnnotationsChanged };
    await render({ ...props, displayMode: 'book' });
    installPositionGeometry();
    tap(360, 300);
    expect(shownPage()).toBe(1);
    await render({
      ...props,
      displayMode: 'book',
      page: 0,
      annotationMode: 'eraser',
      annotations: JSON.stringify({
        version: 1,
        annotations: [
          {
            id: 'highlight',
            page: 0,
            type: 'highlight',
            color: '#ff0',
            alpha: 0.5,
            bounds: { x: 340, y: 280, width: 40, height: 40 },
          },
        ],
      }),
    });
    const canvas = view().querySelector('[data-pdf-page="0"] [data-pdf-layer="annotations"]')!;
    tap(360, 300, canvas);
    expect(
      JSON.parse(onAnnotationsChanged.mock.calls[0]![0].nativeEvent.annotations).annotations
    ).toEqual([]);
    drag(360, 300, 300, canvas);
    expect(onMarkerMoved).toHaveBeenCalledTimes(1);
    expect(onMarkerPress).not.toHaveBeenCalled();
  });

  it('moves a marker within its page, reports once on release, and restores a cancelled drag', async () => {
    setPageCount(2, 400, 600);
    const onMarkerMoved = jest.fn();
    const onMarkerPress = jest.fn();
    const onAnnotationsChanged = jest.fn();
    const markers = JSON.stringify({
      version: 1,
      markers: [
        {
          id: 'movable',
          page: 0,
          point: { x: 100, y: 300 },
          color: '#333',
          movable: true,
          pressable: true,
          accessibilityLabel: 'Movable',
        },
      ],
    });
    const props = {
      displayMode: 'book' as const,
      annotationMode: 'eraser' as const,
      markers,
      onMarkerMoved,
      onMarkerPress,
      onAnnotationsChanged,
    };
    await render(props);
    installPositionGeometry();
    pointer('pointerdown', 105, 300);
    pointer('pointermove', 200, 320);
    expect(onMarkerMoved).not.toHaveBeenCalled();
    pointer('pointercancel', 200, 320);
    tap(100, 300);
    expect(onMarkerPress).toHaveBeenCalledTimes(1);
    expect(onMarkerMoved).not.toHaveBeenCalled();
    pointer('pointerdown', 105, 300);
    pointer('pointermove', 300, 300);
    pointer('pointermove', 500, 300);
    expect(onMarkerMoved).not.toHaveBeenCalled();
    pointer('pointerup', 500, 300);
    expect(onMarkerMoved).toHaveBeenCalledTimes(1);
    expect(onMarkerMoved).toHaveBeenCalledWith({
      nativeEvent: { id: 'movable', page: 0, point: { x: 400, y: 300 } },
    });
    tap(390, 300);
    expect(onMarkerPress).toHaveBeenCalledTimes(2);
    expect(onAnnotationsChanged).not.toHaveBeenCalled();
    expect(shownPage()).toBe(0);
    // A changed markers prop reapplies the host app's location.
    await render({ ...props, markers: markers + ' ' });
    tap(100, 300);
    expect(onMarkerPress).toHaveBeenCalledTimes(3);
  });

  it('uses the rotated crop viewport and current zoom for marker hit testing and dragging', async () => {
    // PDF.js reports the 300 x 100 crop box rotated by 90 degrees as 100 x 300.
    const rotated = {
      view: [50, 80, 350, 180],
      rotate: 90,
      getViewport: jest.fn().mockReturnValue({ width: 100, height: 300 }),
      render: jest.fn().mockReturnValue({ promise: Promise.resolve(), cancel: jest.fn() }),
      cleanup: jest.fn(),
    };
    (pdfjs.getDocument as jest.Mock).mockReturnValue({
      promise: Promise.resolve({
        numPages: 1,
        getPage: jest.fn().mockResolvedValue(rotated),
        loadingTask: { destroy: jest.fn() },
      }),
    });
    const onMarkerMoved = jest.fn();
    const onMarkerPress = jest.fn();
    await render({
      displayMode: 'book',
      markers: JSON.stringify({
        version: 1,
        markers: [
          {
            id: 'crop',
            page: 0,
            point: { x: 50, y: 150 },
            color: '#333',
            pressable: true,
            movable: true,
            accessibilityLabel: 'Crop',
          },
        ],
      }),
      onMarkerPress,
      onMarkerMoved,
    });
    installPositionGeometry();
    zoomIn();
    const rect = view().querySelector('[data-pdf-page="0"]')!.getBoundingClientRect();
    const x = rect.left + rect.width * 0.5;
    const y = rect.top + rect.height * 0.5;
    tap(x, y);
    expect(onMarkerPress).toHaveBeenCalledTimes(1);
    pointer('pointerdown', x, y);
    pointer('pointermove', x + rect.width * 0.25, y - rect.height * 0.1);
    pointer('pointerup', x + rect.width * 0.25, y - rect.height * 0.1);
    const result = onMarkerMoved.mock.calls[0]![0].nativeEvent;
    expect(result.id).toBe('crop');
    expect(result.point.x).toBeCloseTo(75);
    expect(result.point.y).toBeCloseTo(180);
  });

  it('keeps marker presses ahead of the eraser and excludes inert markers from annotation editing', async () => {
    setPageCount(2, 400, 600);
    const onAnnotationsChanged = jest.fn();
    const onMarkerPress = jest.fn();
    const editable: Annotation = {
      id: 'editable',
      page: 0,
      type: 'highlight',
      color: '#ff0',
      alpha: 0.5,
      bounds: { x: 80, y: 280, width: 40, height: 40 },
    };
    const inert = { id: 'marker', page: 0, point: { x: 100, y: 300 }, color: '#333' };
    const markersJson = (pressable: boolean) =>
      JSON.stringify({
        version: 1,
        markers: [
          { ...inert, pressable, accessibilityLabel: 'Marker' },
          { ...inert, id: 'inert-only', point: { x: 300, y: 300 } },
        ],
      });
    const props = {
      annotations: JSON.stringify({ version: 1, annotations: [editable] }),
      onAnnotationsChanged,
      onMarkerPress,
    };
    await render({ ...props, markers: markersJson(true), annotationMode: 'eraser' });
    installPositionGeometry();
    const canvas = view().querySelector('[data-pdf-page="0"] [data-pdf-layer="annotations"]')!;
    tap(100, 300, canvas);
    expect(onMarkerPress).toHaveBeenCalledTimes(1);
    expect(onAnnotationsChanged).not.toHaveBeenCalled();
    await render({ ...props, markers: markersJson(false), annotationMode: 'move' });
    drag(300, 350, 300, canvas);
    expect(onAnnotationsChanged).not.toHaveBeenCalled();
    drag(100, 150, 300, canvas);
    const moved = JSON.parse(
      onAnnotationsChanged.mock.calls[0]![0].nativeEvent.annotations
    ).annotations;
    expect(moved).toEqual([{ ...editable, bounds: { ...editable.bounds, x: 130 } }]);
    await render({
      ...props,
      annotations: JSON.stringify({ version: 1, annotations: moved }),
      markers: markersJson(false),
      annotationMode: 'eraser',
    });
    tap(300, 300, canvas);
    expect(onAnnotationsChanged).toHaveBeenCalledTimes(1);
    tap(150, 300, canvas);
    expect(
      JSON.parse(onAnnotationsChanged.mock.calls[1]![0].nativeEvent.annotations).annotations
    ).toEqual([]);
    expect(view().querySelector('[data-pdf-marker="marker"]')).not.toBeNull();
    expect(view().querySelector('[data-pdf-marker="inert-only"]')).not.toBeNull();
  });

  it('allows a book swipe beginning on a marker that cannot move', async () => {
    setPageCount(3, 400, 600);
    const onMarkerPress = jest.fn();
    await render({
      displayMode: 'book',
      markers: JSON.stringify({
        version: 1,
        markers: [
          {
            id: 'swipe',
            page: 0,
            point: { x: 300, y: 300 },
            color: '#333',
            pressable: true,
            accessibilityLabel: 'Swipe',
          },
        ],
      }),
      onMarkerPress,
    });
    installPositionGeometry();
    swipe(300, 100);
    expect(shownPage()).toBe(1);
    expect(onMarkerPress).not.toHaveBeenCalled();
  });

  it('pulses a known marker for a second without navigating, and ignores an unknown id', async () => {
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({
      ref,
      markers: JSON.stringify({
        version: 1,
        markers: [
          {
            id: 'pulse',
            page: 0,
            point: { x: 100, y: 300 },
            color: '#333',
          },
        ],
      }),
    });
    installPositionGeometry();
    const position = await ref.current!.getPosition();
    const marker = view().querySelector('[data-pdf-marker="pulse"]')!;
    await act(async () => ref.current!.pulseMarker('unknown'));
    expect(marker.hasAttribute('data-pdf-marker-pulsing')).toBe(false);
    await act(async () => ref.current!.pulseMarker('pulse'));
    expect(marker.hasAttribute('data-pdf-marker-pulsing')).toBe(true);
    expect(await ref.current!.getPosition()).toEqual(position);
    finishAnimations();
    expect(marker.hasAttribute('data-pdf-marker-pulsing')).toBe(false);
  });

  it('applies live marker changes without interrupting an existing ink stroke or moving the view', async () => {
    const ref = createRef<ExpoPdfMarkupViewRef>();
    const onAnnotationsChanged = jest.fn();
    const onMarkerPress = jest.fn();
    setPageCount(2, 400, 800);
    const marker = {
      id: 'a',
      page: 0,
      point: { x: 100, y: 300 },
      color: '#333',
      pressable: true,
      accessibilityLabel: 'A',
    };
    const props = { ref, annotationMode: 'ink' as const, onAnnotationsChanged, onMarkerPress };
    const data = (markers: unknown[]) => JSON.stringify({ version: 1, markers });
    await render({ ...props, markers: data([marker]) });
    installPositionGeometry();
    view().scrollTop = 100;
    const position = await ref.current!.getPosition();
    const canvas = view().querySelector('[data-pdf-page="0"] [data-pdf-layer="annotations"]')!;
    pointer('pointerdown', 40, 100, canvas);
    pointer('pointermove', 60, 100, canvas);
    await render({ ...props, markers: data([{ ...marker, point: { x: 70, y: 600 } }]) });
    pointer('pointermove', 100, 100, canvas);
    pointer('pointerup', 120, 100, canvas);
    expect(onMarkerPress).not.toHaveBeenCalled();
    expect(
      JSON.parse(onAnnotationsChanged.mock.calls[0]![0].nativeEvent.annotations).annotations
    ).toEqual([
      expect.objectContaining({
        type: 'ink',
        paths: [
          expect.arrayContaining([
            { x: 40, y: 700 },
            { x: 100, y: 700 },
          ]),
        ],
      }),
    ]);
    expect(await ref.current!.getPosition()).toEqual(position);
  });

  it('reapplies the host marker coordinates when the document changes', async () => {
    setPageCount(2, 400, 600);
    const onMarkerPress = jest.fn();
    const onMarkerMoved = jest.fn();
    const props = {
      onMarkerPress,
      onMarkerMoved,
      markers: JSON.stringify({
        version: 1,
        markers: [
          {
            id: 'a',
            page: 0,
            point: { x: 100, y: 300 },
            color: '#333',
            pressable: true,
            movable: true,
            accessibilityLabel: 'A',
          },
        ],
      }),
    };
    await render(props);
    installPositionGeometry();
    drag(100, 200, 300);
    expect(onMarkerMoved).toHaveBeenCalledTimes(1);
    tap(200, 300);
    expect(onMarkerPress).toHaveBeenCalledTimes(1);
    setPageCount(2, 400, 600);
    await render({ ...props, source: 'another.pdf' });
    tap(100, 300);
    expect(onMarkerPress).toHaveBeenCalledTimes(2);
    tap(200, 300);
    expect(onMarkerPress).toHaveBeenCalledTimes(2);
  });

  it('returns no position and declines moves without a document', async () => {
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ source: '', ref });

    expect(await ref.current!.getPosition()).toBeNull();
    expect(await ref.current!.showPoint({ page: 0, point: { x: 0, y: 0 } })).toBe(false);
    expect(await ref.current!.restorePosition({ page: 0, point: { x: 0, y: 0 }, zoom: 1 })).toBe(
      false
    );
  });

  it('can jump to a precise position from the document load callback', async () => {
    const ref = createRef<ExpoPdfMarkupViewRef>();
    let move!: Promise<boolean>;
    await render({
      ref,
      displayMode: 'book',
      page: 0,
      onLoadComplete: () => {
        installPositionGeometry();
        move = ref.current!.showPoint({ page: 2, point: { x: 200, y: 400 } });
      },
    });
    expect(await move).toBe(true);
    expect(shownPage()).toBe(2);
  });

  it('shows a continuous-mode point at the requested inset, including on the current page', async () => {
    setPageCount(3, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref });
    installPositionGeometry();

    let result!: Promise<boolean>;
    await act(async () => {
      result = ref.current!.showPoint({ page: 1, point: { x: 200, y: 400 }, topInset: 50 });
    });
    expect(await result).toBe(true);
    expect(view().scrollTop).toBe(1158);
    expect(view().scrollLeft).toBe(0);
    expect(await ref.current!.getPosition()).toEqual({ page: 1, point: { x: 0, y: 450 }, zoom: 1 });

    await act(async () => {
      result = ref.current!.showPoint({ page: 1, point: { x: 200, y: 200 } });
    });
    expect(await result).toBe(true);
    expect(view().scrollTop).toBe(1408);
  });

  it('clamps a continuous move to the document end and rejects a missing page', async () => {
    setPageCount(3, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    const onPageChanged = jest.fn();
    await render({ ref, onPageChanged });
    installPositionGeometry();
    let result!: Promise<boolean>;

    await act(async () => {
      result = ref.current!.showPoint({ page: 2, point: { x: 200, y: 0 } });
    });
    expect(await result).toBe(true);
    expect(view().scrollTop).toBe(1816);
    expect(await ref.current!.getPosition()).toEqual({ page: 2, point: { x: 0, y: 600 }, zoom: 1 });
    expect(reportedPages(onPageChanged)).toContain(2);
    expect(await ref.current!.showPoint({ page: 3, point: { x: 0, y: 0 } })).toBe(false);
    expect(await ref.current!.restorePosition({ page: -1, point: { x: 0, y: 0 }, zoom: 2 })).toBe(
      false
    );
  });

  it('uses the PDF viewport dimensions after page rotation and crop, including fit margins in book mode', async () => {
    // PDF.js reports the 300 x 100 crop box rotated by 90 degrees as 100 x 300.
    const page = {
      view: [50, 80, 350, 180],
      rotate: 90,
      getViewport: jest.fn().mockReturnValue({ width: 100, height: 300 }),
      render: jest.fn().mockReturnValue({ promise: Promise.resolve(), cancel: jest.fn() }),
      cleanup: jest.fn(),
    };
    (pdfjs.getDocument as jest.Mock).mockReturnValue({
      promise: Promise.resolve({
        numPages: 2,
        getPage: jest.fn().mockResolvedValue(page),
        loadingTask: { destroy: jest.fn() },
      }),
    });
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref, displayMode: 'book' });
    installPositionGeometry();
    let result!: Promise<boolean>;
    await act(async () => {
      result = ref.current!.showPoint({ page: 1, point: { x: 50, y: 150 } });
    });
    expect(await result).toBe(true);
    expect(shownPage()).toBe(1);
    expect(await ref.current!.getPosition()).toEqual({
      page: 1,
      point: { x: -50, y: 300 },
      zoom: 1,
    });
  });

  it.each(['continuous', 'book'] as const)(
    'round-trips saved positions with pinch zoom in %s mode',
    async (displayMode) => {
      setPageCount(3, 400, 800);
      const ref = createRef<ExpoPdfMarkupViewRef>();
      await render({ ref, displayMode });
      installPositionGeometry();
      zoomIn();
      const zoom = (await ref.current!.getPosition())!.zoom;
      expect(zoom).toBeGreaterThan(2);
      let result!: Promise<boolean>;

      await act(async () => {
        result = ref.current!.showPoint({ page: 1, point: { x: 350, y: 350 }, topInset: 10 });
      });
      expect(await result).toBe(true);
      const original = (await ref.current!.getPosition())!;
      expect(original.page).toBe(1);
      expect(original.zoom).toBe(zoom);
      expect(view().scrollLeft).toBeGreaterThan(0);
      expect(original.point.y).toBeGreaterThan(350);
      const { scrollLeft, scrollTop } = view();

      // A horizontally visible point should keep the existing horizontal scroll.
      await act(async () => {
        result = ref.current!.showPoint({ page: 1, point: { x: 350, y: 450 } });
      });
      expect(await result).toBe(true);
      expect(view().scrollLeft).toBeCloseTo(scrollLeft);
      expect(view().scrollTop).not.toBeCloseTo(scrollTop);

      await act(async () => {
        result = ref.current!.restorePosition({ page: 0, point: { x: 0, y: 800 }, zoom: 1 });
      });
      expect(await result).toBe(true);
      expect((await ref.current!.getPosition())!.zoom).toBe(1);
      const saved = JSON.parse(JSON.stringify(original)) as typeof original;
      await act(async () => {
        result = ref.current!.restorePosition(saved);
      });
      expect(await result).toBe(true);
      const restored = (await ref.current!.getPosition())!;
      expect(restored.page).toBe(original.page);
      expect(restored.zoom).toBe(original.zoom);
      expect(restored.point.x).toBeCloseTo(original.point.x);
      expect(restored.point.y).toBeCloseTo(original.point.y);
      expect(view().scrollLeft).toBeCloseTo(scrollLeft);
      expect(view().scrollTop).toBeCloseTo(scrollTop);
    }
  );

  it('restores a saved position against the new layout after a mode switch and resize', async () => {
    setPageCount(3, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref });
    const resizeGeometry = installPositionGeometry();
    let result!: Promise<boolean>;
    const position = { page: 1, point: { x: 150, y: 600 }, zoom: 2 };
    await act(async () => {
      result = ref.current!.restorePosition(position);
    });
    expect(await result).toBe(true);
    expect(await ref.current!.getPosition()).toEqual(position);
    await render({ ref, displayMode: 'book' });
    resizeGeometry(500, 400);
    await act(async () => {
      result = ref.current!.restorePosition(position);
    });
    expect(await result).toBe(true);
    expect(await ref.current!.getPosition()).toEqual(position);
  });

  it('waits for the new book layout when zoom exposes scrollbars', async () => {
    setPageCount(3, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref, displayMode: 'book' });
    const resizeGeometry = installPositionGeometry();
    // The browser's scrollbars appear before ResizeObserver delivers the new content box.
    resizeGeometry(385, 585, false);
    const position = { page: 1, point: { x: 100, y: 500 }, zoom: 2 };
    let move!: Promise<boolean>;
    const settled = jest.fn();
    await act(async () => {
      move = ref.current!.restorePosition(position);
      void move.then(settled);
    });
    expect(settled).not.toHaveBeenCalled();
    resizeGeometry(385, 585);
    expect(await move).toBe(true);
    const saved = (await ref.current!.getPosition())!;
    expect(saved.page).toBe(position.page);
    expect(saved.zoom).toBe(position.zoom);
    expect(saved.point.x).toBeCloseTo(position.point.x);
    expect(saved.point.y).toBeCloseTo(position.point.y);
  });

  it('slides to a non-adjacent fit-book page and cancels an interrupted slide', async () => {
    setPageCount(4, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref, displayMode: 'book' });
    installPositionGeometry();
    let result!: Promise<boolean>;
    const arrived = jest.fn();
    const options = { page: 3, point: { x: 200, y: 400 }, animated: true };
    await act(async () => {
      result = ref.current!.showPoint(options);
      void result.then(arrived);
    });
    expect(shownPage()).toBe(0);
    expect(view().querySelector('[data-book-slot="3"]')).not.toBeNull();
    act(() => jest.advanceTimersByTime(60));
    expect(arrived).not.toHaveBeenCalled();
    pointer('pointerdown', 200, 300);
    expect(await result).toBe(false);
    pointer('pointercancel', 200, 300);
    finishAnimations();
    expect(shownPage()).toBe(0);
    await act(async () => {
      result = ref.current!.showPoint(options);
    });
    finishAnimations();
    expect(await result).toBe(true);
    expect(shownPage()).toBe(3);

    const saved = await ref.current!.getPosition();
    await act(async () => {
      result = ref.current!.restorePosition(
        { page: 0, point: { x: 0, y: 800 }, zoom: 1 },
        { animated: true }
      );
    });
    act(() => jest.advanceTimersByTime(60));
    await act(async () => {
      expect(await ref.current!.getPosition()).toEqual(saved);
    });
    expect(await result).toBe(false);
    finishAnimations();
    expect(shownPage()).toBe(3);
  });

  it('lands immediately in fit-book mode with reduced motion', async () => {
    setPageCount(3, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref, displayMode: 'book' });
    installPositionGeometry();
    const previous = window.matchMedia;
    window.matchMedia = jest.fn().mockReturnValue({ matches: true });
    try {
      let result!: Promise<boolean>;
      await act(async () => {
        result = ref.current!.showPoint({ page: 2, point: { x: 0, y: 600 }, animated: true });
      });
      expect(await result).toBe(true);
      expect(shownPage()).toBe(2);
    } finally {
      window.matchMedia = previous;
    }
  });

  it('cancels a zoomed book move when the reader turns a page', async () => {
    setPageCount(3, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref, displayMode: 'book' });
    installPositionGeometry();
    zoomIn();
    let result!: Promise<boolean>;
    await act(async () => {
      result = ref.current!.showPoint({ page: 1, point: { x: 300, y: 300 }, animated: true });
    });
    act(() => jest.advanceTimersByTime(40));
    press('ArrowRight');
    expect(await result).toBe(false);
    expect(shownPage()).toBe(2);
    expect((await ref.current!.getPosition())!.zoom).toBe(1);
  });

  it('settles animated moves only on arrival and resolves false if interrupted by touch, a call or page prop', async () => {
    setPageCount(3, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref });
    installPositionGeometry();
    const options = { page: 2, point: { x: 0, y: 600 }, animated: true };
    let result!: Promise<boolean>;
    const arrived = jest.fn();
    await act(async () => {
      result = ref.current!.showPoint(options);
      void result.then(arrived);
    });
    expect(arrived).not.toHaveBeenCalled();
    act(() => jest.advanceTimersByTime(40));
    expect(view().scrollTop).toBeGreaterThan(0);
    pointer('pointerdown', 100, 100);
    expect(await result).toBe(false);
    const interruptedTop = view().scrollTop;
    finishAnimations();
    expect(view().scrollTop).toBe(interruptedTop);

    await act(async () => {
      result = ref.current!.showPoint(options);
    });
    await ref.current!.getPosition();
    expect(await result).toBe(false);

    await act(async () => {
      result = ref.current!.showPoint(options);
    });
    let replacement!: Promise<boolean>;
    await act(async () => {
      replacement = ref.current!.showPoint({ page: 0, point: { x: 0, y: 800 } });
    });
    expect(await result).toBe(false);
    expect(await replacement).toBe(true);
    expect(view().scrollTop).toBe(0);

    await act(async () => {
      result = ref.current!.showPoint(options);
    });
    await render({ ref, page: 1 });
    expect(await result).toBe(false);

    await act(async () => {
      result = ref.current!.showPoint(options);
    });
    finishAnimations();
    expect(await result).toBe(true);
    expect(view().scrollTop).toBe(1816);
  });

  it('respects reduced motion for an animated move', async () => {
    setPageCount(3, 400, 800);
    const ref = createRef<ExpoPdfMarkupViewRef>();
    await render({ ref });
    installPositionGeometry();
    const previous = window.matchMedia;
    window.matchMedia = jest.fn().mockReturnValue({ matches: true });
    try {
      let result!: Promise<boolean>;
      await act(async () => {
        result = ref.current!.showPoint({ page: 1, point: { x: 0, y: 600 }, animated: true });
      });
      expect(await result).toBe(true);
      expect(view().scrollTop).toBe(1008);
    } finally {
      window.matchMedia = previous;
    }
  });

  it('swiping left turns to the next page and reports it once', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPageChanged });
    onPageChanged.mockClear();

    swipe(300, 100);

    expect(reportedPages(onPageChanged)).toEqual([1]);
  });
  it('shows one page, fitted to the whole view', async () => {
    await render({ displayMode: 'book' });

    expect(visiblePages()).toEqual([0]);
    const page = view().querySelector('[data-book-slot="0"] [data-pdf-page]') as HTMLElement;
    // 612 x 792 pt into 400 x 600 px: the width is the tighter fit.
    expect(parseFloat(page.style.width)).toBeCloseTo(400);
    expect(parseFloat(page.style.height)).toBeCloseTo((792 * 400) / 612, 0);
  });

  it('fits a page to the height when the view is wide', async () => {
    await render({ displayMode: 'book' });
    resize(1000, 300);

    const page = view().querySelector('[data-book-slot="0"] [data-pdf-page]') as HTMLElement;
    expect(parseFloat(page.style.height)).toBeCloseTo(300);
    expect(parseFloat(page.style.width)).toBeCloseTo((612 * 300) / 792, 0);
  });

  it('reports the first page when the document opens in book mode', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPageChanged });

    expect(onPageChanged).toHaveBeenCalledTimes(1);
    expect(onPageChanged.mock.calls[0][0].nativeEvent).toEqual({
      page: 0,
      pageCount: 5,
      pageWidth: 612,
      pageHeight: 792,
    });
  });

  it('swiping right turns back to the previous page', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 2, onPageChanged });
    onPageChanged.mockClear();

    swipe(100, 300);

    expect(reportedPages(onPageChanged)).toEqual([1]);
    expect(shownPage()).toBe(1);
  });

  it('slides the page left for next and right for previous', async () => {
    await render({ displayMode: 'book', page: 2 });

    drag(300, 100);
    // The strip moves a whole view to the left, bringing in the next page from the right.
    expect(pageStrip().style.transform).toBe(`translateX(${-2 * VIEW_WIDTH}px)`);
    expect(pageStrip().style.transition).toContain('transform');
    finishAnimations();
    expect(shownPage()).toBe(3);
    expect(pageStrip().style.transform).toBe(`translateX(${-VIEW_WIDTH}px)`);

    drag(100, 300);
    expect(pageStrip().style.transform).toBe('translateX(0px)');
    finishAnimations();
    expect(shownPage()).toBe(2);
  });

  it('a short or mostly vertical drag does not turn the page', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 2, onPageChanged });
    onPageChanged.mockClear();

    swipe(200, 180);
    pointer('pointerdown', 200, 100);
    pointer('pointermove', 140, 400);
    pointer('pointerup', 140, 400);
    finishAnimations();

    expect(onPageChanged).not.toHaveBeenCalled();
    expect(shownPage()).toBe(2);
  });

  it('a slow swipe turns only past a quarter of the width, as on iOS and Android', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 2, onPageChanged });
    onPageChanged.mockClear();

    timedSwipe(300, 210, 1000); // 90 px of 400, slowly
    expect(onPageChanged).not.toHaveBeenCalled();

    timedSwipe(300, 190, 1000); // 110 px
    expect(reportedPages(onPageChanged)).toEqual([3]);
  });

  it('a quick flick turns the page over a short distance', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 2, onPageChanged });
    onPageChanged.mockClear();

    timedSwipe(300, 260, 40); // 40 px in 40 ms: 1 px/ms, past the 0.5 px/ms fling speed
    expect(reportedPages(onPageChanged)).toEqual([3]);

    timedSwipe(100, 140, 40);
    expect(reportedPages(onPageChanged)).toEqual([3, 2]);
  });

  it('tapping the outer quarter turns the page, and a tap in the middle does not', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 2, onPageChanged });
    onPageChanged.mockClear();

    tap(VIEW_WIDTH - 20);
    expect(reportedPages(onPageChanged)).toEqual([3]);

    tap(20);
    expect(reportedPages(onPageChanged)).toEqual([3, 2]);

    tap(VIEW_WIDTH / 2);
    tap(VIEW_WIDTH * 0.26);
    tap(VIEW_WIDTH * 0.74);
    expect(reportedPages(onPageChanged)).toEqual([3, 2]);
  });

  it('edge zones are at least 44 px wide on a narrow view', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 2, onPageChanged });
    resize(120, 600);
    onPageChanged.mockClear();

    tap(40); // inside 44 px, though outside the outer quarter (30 px)
    expect(reportedPages(onPageChanged)).toEqual([1]);

    tap(60);
    expect(reportedPages(onPageChanged)).toEqual([1]);
  });

  it('bounces at the first page without turning or reporting', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPageChanged });
    onPageChanged.mockClear();

    drag(100, 300);
    // Past the first page the strip springs back to rest.
    expect(pageStrip().style.transform).toBe(`translateX(${-VIEW_WIDTH}px)`);
    finishAnimations();
    tap(20);

    expect(onPageChanged).not.toHaveBeenCalled();
    expect(shownPage()).toBe(0);
    expect(pageStrip().style.transform).toBe(`translateX(${-VIEW_WIDTH}px)`);
  });

  it('bounces at the last page and never wraps round', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 4, onPageChanged });
    onPageChanged.mockClear();

    swipe(300, 100);
    tap(VIEW_WIDTH - 20);

    expect(onPageChanged).not.toHaveBeenCalled();
    expect(shownPage()).toBe(4);
  });

  it('never turns a one-page PDF', async () => {
    setPageCount(1);
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPageChanged });
    onPageChanged.mockClear();

    swipe(300, 100);
    swipe(100, 300);
    tap(VIEW_WIDTH - 20);
    tap(20);

    expect(onPageChanged).not.toHaveBeenCalled();
    expect(visiblePages()).toEqual([0]);
  });

  it('page jumps straight to that page and reports it', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPageChanged });
    onPageChanged.mockClear();

    await render({ displayMode: 'book', page: 3, onPageChanged });

    expect(reportedPages(onPageChanged)).toEqual([3]);
    expect(visiblePages()).toEqual([3]);
  });

  it('a quick second turn starts from the page the first was going to', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPageChanged });
    onPageChanged.mockClear();

    drag(300, 100);
    drag(300, 100);
    finishAnimations();

    expect(reportedPages(onPageChanged)).toEqual([1, 2]);
    expect(shownPage()).toBe(2);
  });

  it('switching between continuous and book keeps the current page', async () => {
    const scrollIntoView = jest.fn();
    Element.prototype.scrollIntoView = scrollIntoView;
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPageChanged });
    swipe(300, 100);
    swipe(300, 100);
    onPageChanged.mockClear();

    await render({ displayMode: 'continuous', onPageChanged });
    expect(view().querySelectorAll('[data-pdf-page]')).toHaveLength(5);
    expect(scrollIntoView.mock.contexts.at(-1)).toBe(view().querySelector('[data-pdf-page="2"]'));

    await render({ displayMode: 'book', onPageChanged });
    expect(visiblePages()).toEqual([2]);
    expect(onPageChanged).not.toHaveBeenCalled();
  });

  it('switching to book shows the page the reader scrolled to in continuous mode', async () => {
    const onPageChanged = jest.fn();
    await render({ onPageChanged });
    scrollContinuousTo(3);
    expect(reportedPages(onPageChanged).at(-1)).toBe(3);
    onPageChanged.mockClear();

    await render({ displayMode: 'book', onPageChanged });

    expect(visiblePages()).toEqual([3]);
    expect(onPageChanged).not.toHaveBeenCalled();
  });

  it('resizing keeps the current page without reloading the document', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPageChanged });
    swipe(300, 100);
    onPageChanged.mockClear();
    const loads = (pdfjs.getDocument as jest.Mock).mock.calls.length;

    resize(800, 500);
    await flush();

    expect(visiblePages()).toEqual([1]);
    expect(onPageChanged).not.toHaveBeenCalled();
    expect((pdfjs.getDocument as jest.Mock).mock.calls.length).toBe(loads);
  });

  it('continuous mode keeps the 1.1.4 resize events: a width change re-fires load and page', async () => {
    const onLoadComplete = jest.fn();
    const onPageChanged = jest.fn();
    await render({ onLoadComplete, onPageChanged });
    scrollContinuousTo(2);
    expect(onLoadComplete).toHaveBeenCalledTimes(1);
    onLoadComplete.mockClear();
    onPageChanged.mockClear();

    resize(800, VIEW_HEIGHT);
    await flush();
    expect(onLoadComplete).toHaveBeenCalledTimes(1);
    expect(onLoadComplete.mock.calls[0][0].nativeEvent).toEqual({ pageCount: 5 });
    // The re-laid-out pages are observed afresh, so the page in view is reported again.
    scrollContinuousTo(2);
    expect(reportedPages(onPageChanged)).toEqual([2]);

    // As in 1.1.4, only the width matters: a height change fires nothing.
    onLoadComplete.mockClear();
    onPageChanged.mockClear();
    resize(800, 300);
    await flush();
    scrollContinuousTo(2);
    expect(onLoadComplete).not.toHaveBeenCalled();
    expect(onPageChanged).not.toHaveBeenCalled();
  });

  it('switching mode is not a resize: no extra load event in either direction', async () => {
    const onLoadComplete = jest.fn();
    await render({ displayMode: 'book', onLoadComplete });
    resize(800, 500);
    await render({ displayMode: 'continuous', onLoadComplete });
    await render({ displayMode: 'book', onLoadComplete });
    await flush();

    expect(onLoadComplete).toHaveBeenCalledTimes(1);
  });

  it('zoomed in beyond fit, a swipe pans and edge taps do not turn', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 2, onPageChanged });
    onPageChanged.mockClear();
    zoomIn();

    let scrollLeft = 300;
    Object.defineProperty(view(), 'scrollLeft', {
      configurable: true,
      get: () => scrollLeft,
      set: (value: number) => {
        scrollLeft = value;
      },
    });
    swipe(300, 100);
    tap(VIEW_WIDTH - 20);
    tap(20);

    expect(onPageChanged).not.toHaveBeenCalled();
    expect(scrollLeft).toBe(500);
  });

  it('turning by page resets the new page to fit', async () => {
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', page: 2, onPageChanged });
    zoomIn();
    await render({ displayMode: 'book', page: 3, onPageChanged });
    onPageChanged.mockClear();

    // Back at fit, so edge taps turn again.
    tap(VIEW_WIDTH - 20);
    expect(reportedPages(onPageChanged)).toEqual([4]);
  });

  it.each(['ink', 'highlight', 'underline', 'text', 'stamp', 'move', 'eraser'] as const)(
    'with the %s tool active, swipes and edge taps never turn the page',
    async (annotationMode) => {
      const onPageChanged = jest.fn();
      await render({
        displayMode: 'book',
        page: 2,
        annotationMode,
        stampText: 'S',
        onPageChanged,
        onTextInputRequested: async () => null,
      });
      onPageChanged.mockClear();
      const canvas = view().querySelectorAll('[data-book-slot="2"] canvas')[1]!;

      drag(300, 100, VIEW_HEIGHT / 2, canvas);
      drag(100, 300, VIEW_HEIGHT / 2, canvas);
      finishAnimations();
      tap(VIEW_WIDTH - 20, VIEW_HEIGHT / 2, canvas);
      tap(20, VIEW_HEIGHT / 2, canvas);
      await flush();

      expect(onPageChanged).not.toHaveBeenCalled();
      expect(shownPage()).toBe(2);
    }
  );

  it('markup lands on the page where it was drawn', async () => {
    const onAnnotationsChanged = jest.fn();
    await render({ displayMode: 'book', page: 3, annotationMode: 'ink', onAnnotationsChanged });
    const canvas = view().querySelectorAll('[data-book-slot="3"] canvas')[1]!;

    drag(100, 200, 100, canvas);

    const json = onAnnotationsChanged.mock.calls.at(-1)[0].nativeEvent.annotations;
    expect(JSON.parse(json).annotations).toEqual([
      expect.objectContaining({ type: 'ink', page: 3 }),
    ]);
  });

  it('continuous mode still shows every page and ignores swipes and taps', async () => {
    const onPageChanged = jest.fn();
    await render({ onPageChanged });
    onPageChanged.mockClear();

    swipe(300, 100);
    tap(VIEW_WIDTH - 20);
    expect(onPageChanged).not.toHaveBeenCalled();

    scrollContinuousTo(1);
    expect(reportedPages(onPageChanged)).toEqual([1]);
    expect(view().getAttribute('data-display-mode')).toBe('continuous');
    expect(view().querySelectorAll('[data-pdf-page]')).toHaveLength(5);
    expect(view().querySelector('[data-book-slot]')).toBeNull();
    expect(view().style.overflowY).toBe('scroll');
  });

  it('reports the visible-page point of a tap on a scrolled continuous page', async () => {
    setPageCount(3, 800, 1000);
    const onPagePress = jest.fn();
    await render({ onPagePress });
    const page = mockPageBounds(1, 20, 80, 400, 500);

    tap(60, 480, page);

    expect(onPagePress).toHaveBeenCalledTimes(1);
    expect(onPagePress).toHaveBeenCalledWith({
      nativeEvent: { page: 1, point: { x: 80, y: 200 } },
    });
  });

  // PDF.js reports the viewport dimensions of the rotated crop box; the view must use that
  // visible-page rectangle, even for a nonzero crop origin or a landscape rotation.
  it.each([
    {
      name: 'rotated',
      width: 1000,
      height: 800,
      top: 140,
      cssHeight: 320,
      x: 32,
      y: 412,
      point: { x: 80, y: 120 },
    },
    {
      name: 'cropped',
      width: 600,
      height: 840,
      top: 20,
      cssHeight: 560,
      x: 60,
      y: 500,
      point: { x: 90, y: 120 },
    },
  ])(
    'reports coordinates in the $name page viewport',
    async ({ width, height, top, cssHeight, x, y, point }) => {
      setPageCount(1, width, height);
      const onPagePress = jest.fn();
      await render({ displayMode: 'book', edgeTapsTurnPages: false, onPagePress });
      const page = mockPageBounds(0, 0, top, 400, cssHeight);
      expect(page.style.width).toBe('400px');
      expect(page.style.height).toBe(`${cssHeight}px`);

      tap(x, y);
      expect(onPagePress).toHaveBeenCalledWith({ nativeEvent: { page: 0, point } });
    }
  );

  it.each(['continuous', 'book'] as const)(
    'reports the same visible-page point after zooming in %s mode',
    async (displayMode) => {
      setPageCount(1, 800, 1000);
      const onPagePress = jest.fn();
      await render({ displayMode, onPagePress });
      act(() => {
        view().dispatchEvent(
          new WheelEvent('wheel', {
            bubbles: true,
            cancelable: true,
            ctrlKey: true,
            deltaY: -100,
            clientX: 200,
            clientY: 300,
          })
        );
      });
      finishAnimations();
      // One 10% zoom step, with the pointer as the zoom origin, scrolls the content to (20, 30).
      const top = displayMode === 'book' ? 25 : -30;
      mockPageBounds(0, -20, top, 440, 550);

      tap(24, top + 440);
      expect(onPagePress).toHaveBeenCalledTimes(1);
      expect(onPagePress).toHaveBeenCalledWith({
        nativeEvent: { page: 0, point: { x: 80, y: 200 } },
      });
    }
  );

  it('switches edge taps between navigation and page presses without moving the view', async () => {
    setPageCount(3, 800, 1000);
    const onPagePress = jest.fn();
    const onPageChanged = jest.fn();
    await render({ displayMode: 'book', onPagePress, onPageChanged });
    mockPageBounds(0, 0, 50, 400, 500);
    tap(380);
    expect(shownPage()).toBe(1);
    expect(onPagePress).not.toHaveBeenCalled();

    await render({ displayMode: 'book', edgeTapsTurnPages: false, onPagePress, onPageChanged });
    expect(shownPage()).toBe(1);
    mockPageBounds(1, 0, 50, 400, 500);
    tap(380);
    expect(shownPage()).toBe(1);
    expect(onPagePress).toHaveBeenCalledTimes(1);
    expect(onPagePress).toHaveBeenCalledWith({
      nativeEvent: { page: 1, point: { x: 760, y: 500 } },
    });

    swipe(300, 100);
    expect(shownPage()).toBe(2);
    press('ArrowLeft');
    expect(shownPage()).toBe(1);
    expect(onPagePress).toHaveBeenCalledTimes(1);

    await render({ displayMode: 'book', edgeTapsTurnPages: true, onPagePress, onPageChanged });
    tap(20);
    expect(shownPage()).toBe(0);
    expect(onPagePress).toHaveBeenCalledTimes(1);
  });

  it.each(['continuous', 'book'] as const)(
    'reports only an ordinary single tap in %s mode',
    async (displayMode) => {
      setPageCount(3, 800, 1000);
      const onPagePress = jest.fn();
      const props = { displayMode, edgeTapsTurnPages: false, onPagePress };
      await render(props);
      const page = mockPageBounds(0, 0, 50, 400, 500);

      // Two nearby edge taps within the double-tap interval.
      pointer('pointerdown', 380, 300);
      pointer('pointerup', 380, 300);
      act(() => jest.advanceTimersByTime(100));
      pointer('pointerdown', 381, 301);
      pointer('pointerup', 381, 301);
      finishAnimations();
      expect(onPagePress).not.toHaveBeenCalled();

      // A drag returning to its origin, a long press, a pinch, cancellation and blank space.
      pointer('pointerdown', 200, 300);
      pointer('pointermove', 200, 380);
      pointer('pointerup', 200, 300);
      pointer('pointerdown', 200, 300);
      act(() => jest.advanceTimersByTime(700));
      pointer('pointerup', 200, 300);
      pointer('pointerdown', 200, 300);
      pointer('pointerdown', 180, 300, view(), 2);
      pointer('pointermove', 160, 300, view(), 2);
      pointer('pointerup', 160, 300, view(), 2);
      pointer('pointerup', 200, 300);
      pointer('pointerdown', 200, 300);
      pointer('pointercancel', 200, 300);
      tap(200, 20);
      expect(onPagePress).not.toHaveBeenCalled();

      await render({ ...props, annotationMode: 'move' });
      tap(200, 300, page.querySelector('[data-pdf-layer="annotations"]')!);
      expect(onPagePress).not.toHaveBeenCalled();

      await render(props);
      tap(200, 300);
      expect(onPagePress).toHaveBeenCalledTimes(1);
      expect(onPagePress).toHaveBeenCalledWith({
        nativeEvent: { page: 0, point: { x: 400, y: 500 } },
      });
    }
  );

  it('uses the second touch-down to recognize a double tap across the timer boundary', async () => {
    setPageCount(1, 800, 1000);
    const onPagePress = jest.fn();
    await render({ displayMode: 'book', edgeTapsTurnPages: false, onPagePress });
    mockPageBounds(0, 0, 50, 400, 500);

    pointer('pointerdown', 380, 300);
    pointer('pointerup', 380, 300);
    act(() => jest.advanceTimersByTime(280));
    pointer('pointerdown', 381, 301);
    act(() => jest.advanceTimersByTime(80));
    expect(onPagePress).not.toHaveBeenCalled();
    pointer('pointerup', 381, 301);
    finishAnimations();
    expect(onPagePress).not.toHaveBeenCalled();

    tap(200, 300);
    expect(onPagePress).toHaveBeenCalledTimes(1);
  });

  it('reports distinct quick taps and a single tap followed by a drag', async () => {
    setPageCount(1, 800, 1000);
    const onPagePress = jest.fn();
    await render({ onPagePress });
    mockPageBounds(0, 0, 50, 400, 500);

    pointer('pointerdown', 100, 300);
    pointer('pointerup', 100, 300);
    act(() => jest.advanceTimersByTime(100));
    tap(300, 300);
    expect(onPagePress.mock.calls.map(([event]) => event.nativeEvent.point)).toEqual([
      { x: 200, y: 500 },
      { x: 600, y: 500 },
    ]);
    onPagePress.mockClear();

    pointer('pointerdown', 100, 300);
    pointer('pointerup', 100, 300);
    act(() => jest.advanceTimersByTime(100));
    drag(100, 200);
    finishAnimations();
    expect(onPagePress).toHaveBeenCalledTimes(1);
    expect(onPagePress).toHaveBeenCalledWith({
      nativeEvent: { page: 0, point: { x: 200, y: 500 } },
    });
  });

  describe('hardware keys', () => {
    it.each(['ArrowRight', 'ArrowDown', 'PageDown'])('%s turns to the next page', async (key) => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();

      press(key);

      expect(reportedPages(onPageChanged)).toEqual([3]);
      expect(shownPage()).toBe(3);
    });

    it.each(['ArrowLeft', 'ArrowUp', 'PageUp'])('%s turns to the previous page', async (key) => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();

      press(key);

      expect(reportedPages(onPageChanged)).toEqual([1]);
      expect(shownPage()).toBe(1);
    });

    it('Space does not turn the page, and is left to the browser', async () => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();

      const event = press(' ');

      expect(onPageChanged).not.toHaveBeenCalled();
      expect(event.defaultPrevented).toBe(false);
    });

    it('continuous mode responds to no keys', async () => {
      const onPageChanged = jest.fn();
      await render({ page: 2, onPageChanged });
      onPageChanged.mockClear();

      for (const key of ['ArrowRight', 'ArrowDown', 'PageDown', 'ArrowLeft']) {
        expect(press(key).defaultPrevented).toBe(false);
      }

      expect(onPageChanged).not.toHaveBeenCalled();
    });

    it.each([
      ['an input', () => document.createElement('input')],
      ['a textarea', () => document.createElement('textarea')],
      [
        'a contenteditable element',
        () => {
          const el = document.createElement('div');
          // jsdom doesn't reflect the contentEditable property, so set the attribute.
          el.setAttribute('contenteditable', 'true');
          el.tabIndex = 0;
          return el;
        },
      ],
    ])('keys are left alone while %s on the host page has focus', async (_name, make) => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();
      const field = make();
      document.body.appendChild(field);
      field.focus();

      const events = ['ArrowRight', 'ArrowLeft', 'PageDown'].map((key) => press(key, field));
      field.remove();

      expect(onPageChanged).not.toHaveBeenCalled();
      expect(events.map((e) => e.defaultPrevented)).toEqual([false, false, false]);
    });

    /** An element with `role`, holding a focusable child with `childRole` (e.g. a tab in a tablist). */
    function widget(role: string, childRole?: string) {
      return () => {
        const el = document.createElement('div');
        el.setAttribute('role', role);
        el.tabIndex = 0;
        if (!childRole) return el;
        const child = document.createElement('div');
        child.setAttribute('role', childRole);
        child.tabIndex = 0;
        el.appendChild(child);
        return el;
      };
    }

    function input(type: string) {
      return () => {
        const el = document.createElement('input');
        el.type = type;
        return el;
      };
    }

    it.each([
      ['a range input', input('range'), false],
      ['a radio button', input('radio'), false],
      ['a select', () => document.createElement('select'), false],
      ['a slider', widget('slider'), false],
      ['a radio in a radiogroup', widget('radiogroup', 'radio'), true],
      ['an option in a listbox', widget('listbox', 'option'), true],
      ['an item in a menu', widget('menu', 'menuitem'), true],
      ['a tab in a tablist', widget('tablist', 'tab'), true],
    ])('keys are left to %s that uses arrows', async (_name, make, focusChild) => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();
      const control = make();
      document.body.appendChild(control);
      const focused = (focusChild ? control.firstElementChild : control) as HTMLElement;
      focused.focus();

      const events = ['ArrowRight', 'ArrowLeft', 'ArrowDown'].map((key) => press(key, focused));
      control.remove();

      expect(onPageChanged).not.toHaveBeenCalled();
      expect(events.map((e) => e.defaultPrevented)).toEqual([false, false, false]);
    });

    it('a checkbox or button with focus still lets keys turn the page', async () => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();
      const checkbox = input('checkbox')();
      const button = document.createElement('button');
      document.body.append(checkbox, button);

      checkbox.focus();
      press('ArrowRight', checkbox);
      button.focus();
      press('ArrowRight', button);
      checkbox.remove();
      button.remove();

      expect(reportedPages(onPageChanged)).toEqual([3, 4]);
    });

    it.each([
      ['hidden', (el: HTMLElement) => (el.hidden = true)],
      ['display: none', (el: HTMLElement) => (el.style.display = 'none')],
      ['visibility: hidden', (el: HTMLElement) => (el.style.visibility = 'hidden')],
    ])('ignores keys while the view is %s, as on a back-stack screen', async (_name, hide) => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();

      hide(container);
      expect(press('ArrowRight').defaultPrevented).toBe(false);
      expect(onPageChanged).not.toHaveBeenCalled();

      container.hidden = false;
      container.removeAttribute('style');
      press('ArrowRight');
      expect(reportedPages(onPageChanged)).toEqual([3]);
    });

    it('ignores keys while the view has no size', async () => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();

      resize(0, 0);
      expect(press('ArrowRight').defaultPrevented).toBe(false);
      expect(onPageChanged).not.toHaveBeenCalled();

      resize(VIEW_WIDTH, VIEW_HEIGHT);
      await flush();
      press('ArrowRight');
      expect(reportedPages(onPageChanged)).toEqual([3]);
    });

    it('coming back from zero size keeps the page, without reloading the document', async () => {
      const onLoadComplete = jest.fn();
      await render({ displayMode: 'book', page: 2, onLoadComplete });
      const loads = (pdfjs.getDocument as jest.Mock).mock.calls.length;

      resize(0, 0);
      resize(VIEW_WIDTH, VIEW_HEIGHT);
      await flush();

      expect(shownPage()).toBe(2);
      expect(onLoadComplete).toHaveBeenCalledTimes(1);
      expect((pdfjs.getDocument as jest.Mock).mock.calls.length).toBe(loads);
    });

    it('bounces at the first and last page, and reports once per turn', async () => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 0, onPageChanged });
      onPageChanged.mockClear();

      act(() => {
        document.body.dispatchEvent(
          new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true, cancelable: true })
        );
      });
      // The strip nudges towards the missing page, then springs back to rest.
      expect(pageStrip().style.transform).toBe(`translateX(${40 - VIEW_WIDTH}px)`);
      finishAnimations();
      expect(pageStrip().style.transform).toBe(`translateX(${-VIEW_WIDTH}px)`);
      expect(shownPage()).toBe(0);

      for (let i = 0; i < 6; i++) press('PageDown');

      expect(reportedPages(onPageChanged)).toEqual([1, 2, 3, 4]);
      expect(shownPage()).toBe(4);
    });

    it('keys still turn the page while zoomed in, and the new page starts at fit', async () => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      onPageChanged.mockClear();
      zoomIn();

      press('ArrowRight');

      expect(reportedPages(onPageChanged)).toEqual([3]);
      expect(visiblePages()).toEqual([3]);
      // Back at fit: the strip of neighbours is shown again, and edge taps turn.
      expect(view().querySelectorAll('[data-book-slot]')).toHaveLength(3);
      tap(VIEW_WIDTH - 20);
      expect(reportedPages(onPageChanged)).toEqual([3, 4]);
    });

    it('a key turn from a zoomed page slides rather than jumps', async () => {
      await render({ displayMode: 'book', page: 2 });
      zoomIn();

      act(() => {
        document.body.dispatchEvent(
          new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true, cancelable: true })
        );
      });
      // First the strip comes back at rest, with no transition...
      expect(pageStrip().style.transform).toBe(`translateX(${-VIEW_WIDTH}px)`);
      expect(pageStrip().style.transition).toBe('none');

      // ...then, a frame or two later, it slides to the next page.
      act(() => {
        jest.advanceTimersByTime(50);
      });
      expect(pageStrip().style.transform).toBe(`translateX(${-2 * VIEW_WIDTH}px)`);
      expect(pageStrip().style.transition).toContain('transform');
      finishAnimations();
      expect(shownPage()).toBe(3);
    });

    it.each(['ink', 'highlight', 'underline', 'text', 'stamp', 'move', 'eraser'] as const)(
      'keys still turn the page with the %s tool active',
      async (annotationMode) => {
        const onPageChanged = jest.fn();
        await render({
          displayMode: 'book',
          page: 2,
          annotationMode,
          stampText: 'S',
          onPageChanged,
        });
        onPageChanged.mockClear();

        press('ArrowRight');
        press('PageUp');
        press('PageUp');

        expect(reportedPages(onPageChanged)).toEqual([3, 2, 1]);
      }
    );

    it.each([{ altKey: true }, { ctrlKey: true }, { metaKey: true }, { shiftKey: true }])(
      'leaves keys pressed with a modifier (%o) to the browser',
      async (modifier) => {
        const onPageChanged = jest.fn();
        await render({ displayMode: 'book', page: 2, onPageChanged });
        onPageChanged.mockClear();

        const event = press('ArrowLeft', document.body, modifier);

        expect(onPageChanged).not.toHaveBeenCalled();
        expect(event.defaultPrevented).toBe(false);
      }
    );

    it('stops listening for keys when switched back to continuous mode', async () => {
      const onPageChanged = jest.fn();
      await render({ displayMode: 'book', page: 2, onPageChanged });
      await render({ displayMode: 'continuous', page: 2, onPageChanged });
      onPageChanged.mockClear();

      expect(press('ArrowRight').defaultPrevented).toBe(false);
      expect(onPageChanged).not.toHaveBeenCalled();
    });
  });

  it.each(['continuous', 'book'] as const)(
    'switches dark pages at the same position and keeps drawing original colours in %s mode',
    async (displayMode) => {
      setPageCount(3, 400, 800);
      const ref = createRef<ExpoPdfMarkupViewRef>();
      const onLoadComplete = jest.fn();
      const onPageChanged = jest.fn();
      const onAnnotationsChanged = jest.fn();
      const props = {
        ref,
        displayMode,
        onLoadComplete,
        onPageChanged,
        onAnnotationsChanged,
        annotationColor: '#4A126A',
        annotationMode: 'ink' as const,
        backgroundColor: '#123456',
      };
      await render(props);
      installPositionGeometry();
      zoomIn();
      let result!: Promise<boolean>;
      await act(async () => {
        result = ref.current!.showPoint({ page: 1, point: { x: 350, y: 350 }, topInset: 10 });
      });
      expect(await result).toBe(true);
      const position = await ref.current!.getPosition();
      expect(position?.page).toBe(1);
      expect(position?.zoom).toBeGreaterThan(1);
      const page = view().querySelector('[data-pdf-page="1"]')!;
      const pdf = page.querySelector<HTMLCanvasElement>('[data-pdf-layer="pdf"]')!;
      const canvas = page.querySelector<HTMLCanvasElement>('[data-pdf-layer="annotations"]')!;
      expect(pdf.style.filter).toBe('');
      onLoadComplete.mockClear();
      onPageChanged.mockClear();
      onAnnotationsChanged.mockClear();
      await render({ ...props, darkPages: true });
      expect(await ref.current!.getPosition()).toEqual(position);
      expect(view().style.backgroundColor).toBe('rgb(18, 52, 86)');
      expect(pdf.style.filter).toBe('invert(0.905)');
      expect(canvas.style.filter).toBe('');
      expect(onLoadComplete).not.toHaveBeenCalled();
      expect(onPageChanged).not.toHaveBeenCalled();
      expect(onAnnotationsChanged).not.toHaveBeenCalled();
      drag(100, 200, 150, canvas);
      expect(emitted(onAnnotationsChanged)).toEqual([
        expect.objectContaining({ type: 'ink', page: 1, color: '#4A126A' }),
      ]);
      await render({ ...props, darkPages: false });
      expect(pdf.style.filter).toBe('');
      expect(await ref.current!.getPosition()).toEqual(position);
      expect(onAnnotationsChanged).toHaveBeenCalledTimes(1);
    }
  );

  it('lets two views of the same PDF display different page colours', async () => {
    await act(async () => {
      root.render(
        <>
          <ExpoPdfMarkupView source="test.pdf" darkPages />
          <ExpoPdfMarkupView source="test.pdf" />
        </>
      );
    });
    await flush();
    const [dark, light] = Array.from(container.children);
    expect(dark!.querySelector<HTMLCanvasElement>('canvas')!.style.filter).toBe('invert(0.905)');
    expect(light!.querySelector<HTMLCanvasElement>('canvas')!.style.filter).toBe('');
  });

  describe('read-only annotations', () => {
    const setJson = (...annotations: Annotation[]) => JSON.stringify({ version: 1, annotations });
    const readonly: Annotation = {
      id: 'shared',
      type: 'ink',
      page: 0,
      color: '#112233',
      lineWidth: 3,
      paths: [
        [
          { x: 100, y: 200 },
          { x: 200, y: 200 },
        ],
      ],
    };
    const editable: Annotation = {
      id: 'shared',
      type: 'highlight',
      page: 0,
      color: '#445566',
      alpha: 0.6,
      bounds: { x: 100, y: 190, width: 100, height: 20 },
    };
    type Paint = { kind: string; color: string; alpha: number };
    let canvasPaints: Map<HTMLCanvasElement, Paint[]>;
    let canvasPathPoints: Map<HTMLCanvasElement, number[][]>;

    beforeEach(() => {
      canvasPaints = new Map();
      canvasPathPoints = new Map();
      HTMLCanvasElement.prototype.getContext = jest.fn(function (this: HTMLCanvasElement) {
        const paints: Paint[] = [];
        const points: number[][] = [];
        canvasPaints.set(this, paints);
        canvasPathPoints.set(this, points);
        const savedAlpha: number[] = [];
        return {
          globalAlpha: 1,
          strokeStyle: '',
          fillStyle: '',
          save() {
            savedAlpha.push(this.globalAlpha);
          },
          restore() {
            this.globalAlpha = savedAlpha.pop()!;
          },
          scale: jest.fn(),
          beginPath: jest.fn(),
          moveTo(x: number, y: number) {
            points.push([x, y]);
          },
          lineTo(x: number, y: number) {
            points.push([x, y]);
          },
          setLineDash: jest.fn(),
          stroke() {
            paints.push({ kind: 'stroke', color: this.strokeStyle, alpha: this.globalAlpha });
          },
          fillRect() {
            paints.push({ kind: 'fillRect', color: this.fillStyle, alpha: this.globalAlpha });
          },
          fillText() {
            paints.push({ kind: 'fillText', color: this.fillStyle, alpha: this.globalAlpha });
          },
          strokeRect() {
            paints.push({ kind: 'strokeRect', color: this.strokeStyle, alpha: this.globalAlpha });
          },
        };
      }) as unknown as typeof HTMLCanvasElement.prototype.getContext;
    });

    function pagePaints(page = 0): Paint[] {
      // Absolutely positioned canvases are stacked in DOM order.
      return Array.from(
        view().querySelectorAll<HTMLCanvasElement>(`[data-pdf-page="${page}"] canvas`)
      ).flatMap((canvas) => canvasPaints.get(canvas) ?? []);
    }

    it.each(['continuous', 'book'] as const)(
      'lightens both annotation layers and previews without changing stored colours in %s mode',
      async (displayMode) => {
        const onAnnotationsChanged = jest.fn();
        await render({
          displayMode,
          darkPages: true,
          annotationMode: 'ink',
          annotationColor: '#000000',
          annotations: setJson({ ...editable, alpha: 0.5, color: '#A9CDEF' }),
          readOnlyAnnotations: setJson({ ...readonly, color: '#4A126A' }),
          onAnnotationsChanged,
        });
        expect(pagePaints()).toEqual([
          { kind: 'stroke', color: '#D5A6F0', alpha: 1 },
          { kind: 'fillRect', color: '#A9CDEF', alpha: 0.5 },
        ]);
        const canvas = editableCanvas();
        pointer('pointerdown', 20, 40, canvas);
        pointer('pointermove', 40, 60, canvas);
        expect(pagePaints()).toContainEqual({ kind: 'stroke', color: '#EDEDED', alpha: 1 });
        pointer('pointerup', 40, 60, canvas);
        expect(emitted(onAnnotationsChanged)).toEqual([
          expect.objectContaining({ color: '#A9CDEF' }),
          expect.objectContaining({ color: '#000000', type: 'ink' }),
        ]);
      }
    );

    it('combines dark markup colour alpha with annotation and layer opacity', async () => {
      const color = '#4A126A80';
      const onAnnotationsChanged = jest.fn();
      await render({
        darkPages: true,
        annotationMode: 'underline',
        annotationColor: color,
        annotations: setJson({ ...editable, color, alpha: 0.5 }),
        readOnlyAnnotations: setJson({ ...editable, color, alpha: 0.5 }),
        readOnlyAnnotationsOpacity: 0.5,
        onAnnotationsChanged,
      });
      // Canvas multiplies the eight-digit CSS colour's source alpha by globalAlpha.
      expect(pagePaints()).toEqual([
        { kind: 'fillRect', color: '#D5A6F080', alpha: 0.25 },
        { kind: 'fillRect', color: '#D5A6F080', alpha: 0.5 },
      ]);
      const canvas = editableCanvas();
      pointer('pointerdown', 20, 40, canvas);
      pointer('pointermove', 40, 60, canvas);
      expect(pagePaints()).toContainEqual({ kind: 'strokeRect', color: '#D5A6F080', alpha: 1 });
      pointer('pointerup', 40, 60, canvas);
      expect(emitted(onAnnotationsChanged)).toContainEqual(
        expect.objectContaining({ type: 'underline', color })
      );
      expect(pagePaints()).toContainEqual({ kind: 'stroke', color: '#D5A6F080', alpha: 1 });
    });

    it.each(['continuous', 'book'] as const)(
      'draws read-only ink beneath editable markup with the same id in %s mode',
      async (displayMode) => {
        await render({
          displayMode,
          readOnlyAnnotations: setJson(readonly),
          annotations: setJson(editable),
          annotationMode: 'move',
        });
        expect(pagePaints()).toEqual([
          { kind: 'stroke', color: '#112233', alpha: 1 },
          { kind: 'fillRect', color: '#445566', alpha: 0.6 },
          { kind: 'strokeRect', color: '#0A84FF', alpha: 1 },
        ]);
      }
    );

    it('multiplies per-annotation opacity for every type, preserving duplicate IDs', async () => {
      const bounds = { x: 100, y: 190, width: 100, height: 20 };
      const props = {
        readOnlyAnnotations: setJson(
          readonly,
          editable,
          { id: 'shared', page: 0, type: 'underline', color: '#778899', bounds },
          { id: 'shared', page: 0, type: 'text', color: '#AABBCC', bounds, contents: 'Note' },
          {
            id: 'shared',
            page: 0,
            type: 'freeText',
            color: '#BBCADD',
            bounds,
            contents: 'Free text',
          },
          { id: 'shared', page: 0, type: 'stamp', color: '#DDEEFF', bounds, text: '🎵' }
        ),
        annotations: setJson(editable),
        onAnnotationsChanged: jest.fn(),
      };
      await render({ ...props, readOnlyAnnotationsOpacity: 0.5 });
      expect(pagePaints()).toEqual([
        { kind: 'stroke', color: '#112233', alpha: 0.5 },
        { kind: 'fillRect', color: '#445566', alpha: 0.3 },
        { kind: 'stroke', color: '#778899', alpha: 0.5 },
        { kind: 'fillText', color: '#AABBCC', alpha: 0.5 },
        { kind: 'fillText', color: '#BBCADD', alpha: 0.5 },
        { kind: 'fillText', color: '#DDEEFF', alpha: 0.5 },
        { kind: 'fillRect', color: '#445566', alpha: 0.6 },
      ]);
      await render({ ...props, readOnlyAnnotationsOpacity: -2 });
      expect(pagePaints().map((paint) => paint.alpha)).toEqual([0, 0, 0, 0, 0, 0, 0.6]);
      await render({ ...props, readOnlyAnnotationsOpacity: 2 });
      expect(pagePaints().map((paint) => paint.alpha)).toEqual([1, 0.6, 1, 1, 1, 1, 0.6]);
      await render(props);
      expect(pagePaints().map((paint) => paint.alpha)).toEqual([1, 0.6, 1, 1, 1, 1, 0.6]);
      expect(props.onAnnotationsChanged).not.toHaveBeenCalled();
    });

    it('loads read-only annotation fonts and ignores completion for a superseded set', async () => {
      let completeFontLoad!: () => void;
      const fontLoad = jest.fn(
        () =>
          new Promise<void>((resolve) => {
            completeFontLoad = resolve;
          })
      );
      Object.defineProperty(document, 'fonts', { configurable: true, value: { load: fontLoad } });
      try {
        await render({
          readOnlyAnnotations: setJson({
            id: 'text',
            page: 0,
            type: 'text',
            color: '#AABBCC',
            bounds: { x: 100, y: 190, width: 100, height: 20 },
            contents: 'Note',
            fontFamily: 'CustomFont',
          }),
        });
        expect(fontLoad).toHaveBeenCalledWith('16px CustomFont');
        await render({ readOnlyAnnotations: setJson(readonly) });
        completeFontLoad();
        await flush();
        expect(pagePaints()).toEqual([{ kind: 'stroke', color: '#112233', alpha: 1 }]);
      } finally {
        delete (document as { fonts?: unknown }).fonts;
      }
    });

    it.each([
      undefined,
      '',
      '{invalid',
      '{"annotations":[null]}',
      JSON.stringify({
        annotations: [
          {
            ...editable,
            type: 'text',
            contents: 'Note',
            fontFamily: { toString: false },
          },
        ],
      }),
      JSON.stringify({
        annotations: [{ ...editable, bounds: { ...editable.bounds, x: { toString: false } } }],
      }),
    ])(
      'clears read-only marks for input %s while retaining the editable set',
      async (readOnlyAnnotations) => {
        const props = { annotations: setJson(editable), onAnnotationsChanged: jest.fn() };
        await render({ ...props, readOnlyAnnotations: setJson(readonly) });
        expect(pagePaints().map((paint) => paint.color)).toEqual(['#112233', '#445566']);
        await render({ ...props, readOnlyAnnotations });
        expect(pagePaints()).toEqual([{ kind: 'fillRect', color: '#445566', alpha: 0.6 }]);
        expect(props.onAnnotationsChanged).not.toHaveBeenCalled();
      }
    );

    const readonlyOnly: Annotation = {
      ...readonly,
      id: 'outside',
      color: '#223344',
      paths: [
        [
          { x: 300, y: 200 },
          { x: 400, y: 200 },
        ],
      ],
    };

    function editableCanvas(): HTMLCanvasElement {
      return view().querySelector('[data-pdf-page="0"] [data-pdf-layer="annotations"]')!;
    }

    it('draws and erases only editable marks, even where layers share an id', async () => {
      const onAnnotationsChanged = jest.fn();
      const props = {
        readOnlyAnnotations: setJson(readonly, readonlyOnly),
        annotations: setJson(editable),
        onAnnotationsChanged,
      };
      await render({ ...props, annotationMode: 'ink' });
      drag(20, 40, 50, editableCanvas());
      expect(emitted(onAnnotationsChanged)).toEqual([
        editable,
        expect.objectContaining({ type: 'ink', page: 0 }),
      ]);
      await render({ ...props, annotationMode: 'eraser' });
      // On the 400px-wide view of a 612pt page, (230, 387) hits only read-only ink.
      tap(230, 387, editableCanvas());
      expect(onAnnotationsChanged).toHaveBeenCalledTimes(1);
      // (98, 387) hits both layers. The editable highlight is erased.
      tap(98, 387, editableCanvas());
      expect(onAnnotationsChanged).toHaveBeenCalledTimes(2);
      expect(emitted(onAnnotationsChanged)).toEqual([
        expect.objectContaining({ type: 'ink', page: 0 }),
      ]);
      expect(
        pagePaints()
          .slice(0, 2)
          .map((paint) => paint.color)
      ).toEqual(['#112233', '#223344']);
    });

    it('ignores a read-only move target and completes an editable move across a layer update', async () => {
      const onAnnotationsChanged = jest.fn();
      const props = {
        readOnlyAnnotations: setJson(readonly, readonlyOnly),
        annotations: setJson(editable),
        onAnnotationsChanged,
        annotationMode: 'move' as const,
      };
      await render(props);
      drag(230, 250, 387, editableCanvas());
      expect(onAnnotationsChanged).not.toHaveBeenCalled();
      const canvas = editableCanvas();
      pointer('pointerdown', 98, 387, canvas);
      pointer('pointermove', 130, 387, canvas);
      await render({
        ...props,
        readOnlyAnnotations: setJson(readonlyOnly),
        readOnlyAnnotationsOpacity: 0.3,
      });
      expect(editableCanvas()).toBe(canvas);
      expect(onAnnotationsChanged).not.toHaveBeenCalled();
      pointer('pointerup', 130, 387, canvas);
      expect(onAnnotationsChanged).toHaveBeenCalledTimes(1);
      const moved = emitted(onAnnotationsChanged);
      expect(moved).toEqual([expect.objectContaining({ id: editable.id, type: 'highlight' })]);
      expect((moved[0] as typeof editable).bounds.x).toBeCloseTo(149, 0);
      expect((moved[0] as typeof editable).bounds.y).toBe(190);
      expect(pagePaints()[0]).toEqual({ kind: 'stroke', color: '#223344', alpha: 0.3 });
    });

    it('creates new text at a read-only text and edits an editable text sharing its id', async () => {
      const editableText: Annotation = {
        id: 'same-note',
        type: 'text',
        page: 0,
        color: '#112233',
        contents: 'Editable',
        bounds: { x: 50, y: 400, width: 100, height: 40 },
      };
      const readOnlyText: Annotation = {
        ...editableText,
        color: '#445566',
        contents: 'Read only',
        bounds: { ...editableText.bounds, x: 300 },
      };
      const onAnnotationsChanged = jest.fn();
      const onTextInputRequested = jest
        .fn()
        .mockResolvedValueOnce('New')
        .mockResolvedValueOnce('Edited');
      await render({
        annotations: setJson(editableText),
        readOnlyAnnotations: setJson(readOnlyText),
        annotationMode: 'text',
        onAnnotationsChanged,
        onTextInputRequested,
      });
      tap(230, 243, editableCanvas());
      await flush();
      expect(onTextInputRequested).toHaveBeenNthCalledWith(
        1,
        expect.objectContaining({ mode: 'create', currentText: undefined })
      );
      expect(emitted(onAnnotationsChanged)).toEqual([
        editableText,
        expect.objectContaining({ type: 'text', contents: 'New' }),
      ]);
      tap(65, 243, editableCanvas());
      await flush();
      expect(onTextInputRequested).toHaveBeenNthCalledWith(
        2,
        expect.objectContaining({ mode: 'edit', currentText: 'Editable' })
      );
      expect(emitted(onAnnotationsChanged)).toEqual([
        expect.objectContaining({ id: 'same-note', contents: 'Edited' }),
        expect.objectContaining({ type: 'text', contents: 'New' }),
      ]);
    });

    it('swaps the sets in one update, drawing and editing only the newly editable set', async () => {
      const onAnnotationsChanged = jest.fn();
      const props = { annotationMode: 'eraser' as const, onAnnotationsChanged };
      await render({
        ...props,
        annotations: setJson(editable),
        readOnlyAnnotations: setJson(readonly),
      });
      await render({
        ...props,
        annotations: setJson(readonly),
        readOnlyAnnotations: setJson(editable),
      });
      expect(onAnnotationsChanged).not.toHaveBeenCalled();
      expect(pagePaints()).toEqual([
        { kind: 'fillRect', color: '#445566', alpha: 0.6 },
        { kind: 'stroke', color: '#112233', alpha: 1 },
        { kind: 'strokeRect', color: '#0A84FF', alpha: 1 },
      ]);
      tap(98, 387, editableCanvas());
      expect(emitted(onAnnotationsChanged)).toEqual([]);
      expect(pagePaints()).toEqual([{ kind: 'fillRect', color: '#445566', alpha: 0.6 }]);
    });

    it.each([
      ['ink', 'stroke'],
      ['highlight', 'strokeRect'],
      ['underline', 'strokeRect'],
    ] as const)(
      'preserves an in-progress %s preview and gesture across read-only changes',
      async (annotationMode, previewKind) => {
        const onAnnotationsChanged = jest.fn();
        const props = { annotationMode, onAnnotationsChanged };
        await render({ ...props, readOnlyAnnotations: setJson(readonly) });
        const canvas = editableCanvas();
        pointer('pointerdown', 20, 40, canvas);
        pointer('pointermove', 40, 60, canvas);
        const preview = { kind: previewKind, color: '#FF0000', alpha: 1 };
        expect(pagePaints()).toContainEqual(preview);
        await render({ ...props, readOnlyAnnotations: undefined });
        expect(editableCanvas()).toBe(canvas);
        expect(pagePaints()).toEqual([preview]);
        expect(onAnnotationsChanged).not.toHaveBeenCalled();
        pointer('pointerup', 40, 60, canvas);
        expect(emitted(onAnnotationsChanged)).toEqual([
          expect.objectContaining({ type: annotationMode, page: 0 }),
        ]);
      }
    );

    it('updates the layer at the current page with no document reload or zoom/scroll change', async () => {
      const onPageChanged = jest.fn();
      const onAnnotationsChanged = jest.fn();
      const props = { displayMode: 'book' as const, page: 2, onPageChanged, onAnnotationsChanged };
      await render({ ...props, readOnlyAnnotations: setJson({ ...readonly, page: 2 }) });
      zoomIn();
      view().scrollLeft = 100;
      view().scrollTop = 200;
      const zoom = (view().firstChild as HTMLElement).style.zoom;
      const loads = (pdfjs.getDocument as jest.Mock).mock.calls.length;
      onPageChanged.mockClear();
      await render({
        ...props,
        readOnlyAnnotations: setJson({ ...editable, page: 2 }),
        readOnlyAnnotationsOpacity: 0.5,
      });
      expect(shownPage()).toBe(2);
      expect((view().firstChild as HTMLElement).style.zoom).toBe(zoom);
      expect(view().scrollLeft).toBe(100);
      expect(view().scrollTop).toBe(200);
      expect(pagePaints(2)).toEqual([{ kind: 'fillRect', color: '#445566', alpha: 0.3 }]);
      expect((pdfjs.getDocument as jest.Mock).mock.calls.length).toBe(loads);
      expect(onPageChanged).not.toHaveBeenCalled();
      expect(onAnnotationsChanged).not.toHaveBeenCalled();
    });

    it('draws array-form ink supplied before loading and reapplies it to a new source', async () => {
      const loadedDoc = setPageCount(1);
      let completeLoad!: () => void;
      const pending = new Promise<typeof loadedDoc>((resolve) => {
        completeLoad = () => resolve(loadedDoc);
      });
      (pdfjs.getDocument as jest.Mock).mockReturnValueOnce({ promise: pending });
      const onAnnotationsChanged = jest.fn();
      const props = {
        readOnlyAnnotations: JSON.stringify({
          version: 1,
          annotations: [
            {
              ...readonly,
              paths: [
                [
                  [100, 200],
                  [200, 200],
                ],
              ],
            },
          ],
        }),
        onAnnotationsChanged,
      };
      await render(props);
      expect(pagePaints()).toEqual([]);
      completeLoad();
      await flush();
      expect(pagePaints()).toEqual([{ kind: 'stroke', color: '#112233', alpha: 1 }]);
      const canvas = view().querySelector<HTMLCanvasElement>(
        '[data-pdf-layer="read-only-annotations"]'
      )!;
      expect(canvas.style.pointerEvents).toBe('none');
      const points = canvasPathPoints.get(canvas)!;
      expect(points).toHaveLength(2);
      expect(points[0]![0]).toBeCloseTo(65.36, 2);
      expect(points[0]![1]).toBeCloseTo(386.93, 2);
      expect(points[1]![0]).toBeCloseTo(130.72, 2);
      expect(points[1]![1]).toBeCloseTo(386.93, 2);
      setPageCount(2);
      await render({ ...props, source: 'other.pdf' });
      expect(pagePaints()).toEqual([{ kind: 'stroke', color: '#112233', alpha: 1 }]);
      expect(pagePaints(1)).toEqual([]);
      expect(onAnnotationsChanged).not.toHaveBeenCalled();
    });
  });

  describe('ink point format', () => {
    beforeEach(() => {
      // jsdom has no FontFaceSet; the fixtures' text annotations ask it to load their fonts.
      Object.defineProperty(document, 'fonts', {
        configurable: true,
        value: { load: jest.fn().mockResolvedValue([]) },
      });
    });

    afterEach(() => {
      delete (document as { fonts?: unknown }).fonts;
    });

    const inkPointsOf = (json: string): unknown[] =>
      (JSON.parse(json) as { annotations: { type: string; paths?: unknown[][] }[] }).annotations
        .filter((annotation) => annotation.type === 'ink')
        .flatMap((annotation) => annotation.paths!.flat());

    async function drawInk(props: Partial<ExpoPdfMarkupViewProps>): Promise<string> {
      const onAnnotationsChanged = jest.fn();
      await render({ displayMode: 'book', annotationMode: 'ink', onAnnotationsChanged, ...props });
      const canvas = view().querySelectorAll('[data-book-slot="0"] canvas')[1]!;
      drag(100, 200, 100, canvas);
      return onAnnotationsChanged.mock.calls.at(-1)[0].nativeEvent.annotations;
    }

    it('writes ink points in object form by default', async () => {
      const points = inkPointsOf(await drawInk({}));

      expect(points.length).toBeGreaterThanOrEqual(2);
      for (const point of points) {
        expect(point).toEqual({ x: expect.any(Number), y: expect.any(Number) });
      }
    });

    it('writes ink points in array form with inkPointFormat="array"', async () => {
      const points = inkPointsOf(await drawInk({ inkPointFormat: 'array' }));

      expect(points.length).toBeGreaterThanOrEqual(2);
      for (const point of points) {
        expect(point).toEqual([expect.any(Number), expect.any(Number)]);
      }
    });

    it('writes nothing when only inkPointFormat changes', async () => {
      const onAnnotationsChanged = jest.fn();
      const annotations = JSON.stringify(objectFormSet);
      await render({ displayMode: 'book', annotations, onAnnotationsChanged });

      await render({
        displayMode: 'book',
        annotations,
        onAnnotationsChanged,
        inkPointFormat: 'array',
      });
      await render({ displayMode: 'book', annotations, onAnnotationsChanged });

      expect(onAnnotationsChanged).not.toHaveBeenCalled();
    });

    it.each([
      ['an object-form set', objectFormSet],
      ['an array-form set', arrayFormSet],
    ])('writes nothing when loading %s', async (_, loaded) => {
      const onAnnotationsChanged = jest.fn();
      await render({ displayMode: 'book', onAnnotationsChanged });

      await render({
        displayMode: 'book',
        annotations: JSON.stringify(loaded),
        onAnnotationsChanged,
        inkPointFormat: 'array',
      });

      expect(onAnnotationsChanged).not.toHaveBeenCalled();
    });

    it.each([
      ['an object-form set', 'array' as const, objectFormSet],
      ['an array-form set', 'object' as const, arrayFormSet],
    ])('writes %s in the chosen form (%s) on the next edit', async (_, inkPointFormat, loaded) => {
      const json = await drawInk({ annotations: JSON.stringify(loaded), inkPointFormat });

      const points = inkPointsOf(json);
      expect(points.length).toBeGreaterThan(2);
      for (const point of points) {
        expect(Array.isArray(point)).toBe(inkPointFormat === 'array');
      }
    });
  });
});
