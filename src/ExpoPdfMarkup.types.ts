import type { Ref } from 'react';
import type { StyleProp, ViewStyle } from 'react-native';

/** Zero-origin visible-page points after page rotation, in PDF points with y increasing upward. */
export type AnnotationPoint = { x: number; y: number };

/**
 * An ink point in array form (`[x, y]`), as it may appear in raw annotation set JSON.
 * Use `parseAnnotations` to read raw JSON; it always returns ink points as {@link AnnotationPoint}.
 */
export type AnnotationPointArray = [number, number];

/**
 * How ink points are written in annotation set JSON:
 * - `'object'`: `{"x": 12.3, "y": 45.6}`, readable by every release of this library.
 * - `'array'`: `[12.3, 45.6]`, shorter, but only readable by releases that include the
 *   array-form readers (see {@link ExpoPdfMarkupViewProps.inkPointFormat}).
 */
export type InkPointFormat = 'object' | 'array';

/** Visible-page rectangle; x/y locate its bottom-left corner. See docs/annotation-coordinates.md. */
export type AnnotationBounds = { x: number; y: number; width: number; height: number };

export type InkAnnotation = {
  id: string;
  type: 'ink';
  page: number;
  color: string;
  lineWidth: number;
  paths: AnnotationPoint[][];
  createdAt?: number;
};

export type HighlightAnnotation = {
  id: string;
  type: 'highlight';
  page: number;
  color: string;
  alpha?: number;
  bounds: AnnotationBounds;
  createdAt?: number;
};

export type UnderlineAnnotation = {
  id: string;
  type: 'underline';
  page: number;
  color: string;
  bounds: AnnotationBounds;
  createdAt?: number;
};

export type TextAnnotation = {
  id: string;
  type: 'text' | 'freeText';
  page: number;
  color: string;
  bounds: AnnotationBounds;
  contents?: string;
  fontSize?: number;
  /**
   * Font family for the text annotation. Platform-specific:
   * - iOS: PostScript name (`"Georgia"`, `"Courier"`) or `undefined` for system font (San Francisco)
   * - Android: family name (`"serif"`, `"monospace"`) or `undefined` for default sans-serif
   * - Web: CSS font family (`"Georgia, serif"`) or `undefined` for `sans-serif`
   */
  fontFamily?: string;
  createdAt?: number;
};

export type StampAnnotation = {
  id: string;
  type: 'stamp';
  page: number;
  /** Colour applied to the text glyph, as a CSS colour string (e.g. `'#FF0000'`). Has no visible effect on full-colour emoji. */
  color: string;
  bounds: AnnotationBounds;
  /** A glyph or short string to render (e.g. an emoji, or a plain character like `'f'`). */
  text: string;
  createdAt?: number;
};

export type Annotation =
  InkAnnotation | HighlightAnnotation | UnderlineAnnotation | TextAnnotation | StampAnnotation;

export type AnnotationsData = {
  version: 1;
  annotations: Annotation[];
};

export type AnnotationMode =
  'none' | 'ink' | 'highlight' | 'underline' | 'text' | 'stamp' | 'eraser' | 'move';

/**
 * Recommended shape for describing a consumer-defined stamp set (e.g. domain-specific glyphs).
 * Purely a convenience type for organizing your own stamp picker UI — never sent to native;
 * extract `text` to set as the `stampText` prop before placement.
 */
export type StampDefinition = {
  id: string;
  label: string;
  text: string;
};

export type TextInputRequest = {
  mode: 'create' | 'edit';
  page: number;
  point: AnnotationPoint;
  currentText?: string;
};

/**
 * How the document's pages are presented.
 * - `'continuous'`: every page stacked in one continuous vertical scroll.
 * - `'book'`: one page at a time, fitted to the view, turned sideways by swiping, tapping near
 *   the left or right edge, or pressing the arrow or Page Up / Page Down keys.
 */
export type DisplayMode = 'continuous' | 'book';

/** Serializable view location, expressed in visible-page coordinates. */
export type ViewPosition = {
  /** 0-based page number. */
  page: number;
  /** The spot at the top-left of the view. May lie outside the page, e.g. in a margin. */
  point: AnnotationPoint;
  /** Relative zoom. 1 is the initial fit for the current display mode. */
  zoom: number;
};

export type ShowPointOptions = {
  page: number;
  point: AnnotationPoint;
  /** Distance below the top of the view, in view points. Defaults to 0. */
  topInset?: number;
  /** Defaults to false. */
  animated?: boolean;
};

export type RestorePositionOptions = {
  /** Defaults to false. */
  animated?: boolean;
};

/** A host-controlled sign drawn above both annotation layers. */
export type Marker = {
  id: string;
  /** Zero-based page index. */
  page: number;
  /** Centre of the circle in visible-page PDF points (origin bottom-left). */
  point: AnnotationPoint;
  /** CSS colour string, e.g. '#336699'. */
  color: string;
  /** Defaults to 'filled'. */
  variant?: 'filled' | 'outlined';
  /** Circle diameter in PDF points. Defaults to 28. */
  size?: number;
  icon?: 'arrow-back' | 'arrow-forward' | 'flag';
  /** Up to three characters, used if there is no recognised icon. */
  text?: string;
  /** Short label shown beside the circle. */
  label?: string;
  /** Defaults to 1. */
  opacity?: number;
  /** Draws an additional ring. */
  selected?: boolean;
  /** Enables pressing the marker or its label. Defaults to false. */
  pressable?: boolean;
  /** Enables dragging within the page. Defaults to false. */
  movable?: boolean;
  /** Accessible name. Supply this for every pressable marker. */
  accessibilityLabel?: string;
};

export type MarkersData = { version: 1; markers: Marker[] };

export type ExpoPdfMarkupViewRef = {
  /** Shows a point while keeping the current zoom. Resolves false if the move cannot finish. */
  showPoint(options: ShowPointOptions): Promise<boolean>;
  /** Highlights a marker for about a second. Unknown IDs have no effect. */
  pulseMarker(id: string): Promise<void>;
  /** Reads the current position, or null if no document is loaded. */
  getPosition(): Promise<ViewPosition | null>;
  /** Restores the location and relative zoom as closely as the layout allows. */
  restorePosition(position: ViewPosition, options?: RestorePositionOptions): Promise<boolean>;
};

export type ExpoPdfMarkupViewProps = {
  /** Optional ref for precise navigation and saving/restoring a view position. */
  ref?: Ref<ExpoPdfMarkupViewRef>;
  /** Absolute local file path of the PDF to display. */
  source: string;
  /**
   * How pages are presented: `'continuous'` vertical scroll, or `'book'` mode with one page at a
   * time. `page` and `onPageChanged` mean the same in both modes. Defaults to `'continuous'`.
   */
  displayMode?: DisplayMode;
  /**
   * Enable taps near the left or right edge to turn pages in book mode. Defaults to `true`.
   * When `false`, edge taps can report `onPagePress` and double-tap zoom works at the edges
   * where supported. Swipes and hardware keys still turn pages. Can change while reading.
   */
  edgeTapsTurnPages?: boolean;
  /**
   * 0-based page number to display. On Android and web, changing this scrolls to the top of the page.
   * When using the ref for precise navigation, avoid feeding `onPageChanged` back into this prop.
   */
  page?: number;
  /** Background colour shown behind the PDF pages. */
  backgroundColor?: string;
  /**
   * Show light content on dark paper, lightening annotations and markers while
   * retaining their stored colours. Colours inside the PDF are inverted, changing
   * their hue. Can change while reading. Defaults to false; has no effect on iOS 15.
   */
  darkPages?: boolean;
  /** Serialised {@link MarkersData} JSON. Updates live; an empty or invalid set clears markers. */
  markers?: string;
  /** Fired when a pressable marker is tapped, ahead of page navigation and annotation tools. */
  onMarkerPress?: (event: { nativeEvent: { id: string } }) => void;
  /** Fired once on release of a movable marker, with its new centre in visible-page PDF points. */
  onMarkerMoved?: (event: {
    nativeEvent: { id: string; page: number; point: AnnotationPoint };
  }) => void;
  /** Serialised {@link AnnotationsData} JSON string to load when the document opens. */
  annotations?: string;
  /**
   * Serialised {@link AnnotationsData} JSON drawn beneath the editable annotations. This layer
   * cannot be edited and is excluded from `onAnnotationsChanged`. An empty or invalid set clears it.
   */
  readOnlyAnnotations?: string;
  /** Opacity of each read-only annotation, multiplied by its own transparency. Defaults to 1, clamped to 0–1. */
  readOnlyAnnotationsOpacity?: number;
  /**
   * How ink points are written in the annotation set JSON passed to `onAnnotationsChanged`:
   * `'object'` (`{"x": …, "y": …}`, the default) or `'array'` (`[x, y]`, smaller). Ink points are
   * rounded to 0.1 pt and consecutive duplicates dropped in both forms, and `version` stays 1.
   *
   * Rollout rule: only choose `'array'` once every version of your app that might read the
   * annotation set includes the release of this library with the array-form readers. Older
   * releases can't read array form (iOS rejects the whole set, Android throws, web draws `NaN`).
   *
   * Changing this prop writes nothing by itself; it applies from the next edit.
   */
  inkPointFormat?: InkPointFormat;
  /**
   * Active annotation tool. Defaults to `'none'` (view-only).
   * On iOS, highlight/underline use a one-finger area drag on scanned and text-bearing pages.
   * Set `'none'` for touch navigation/zoom; `page` and book-mode hardware keys remain available.
   */
  annotationMode?: AnnotationMode;
  /** Colour applied to new annotations, as a CSS colour string (e.g. `'#FF0000'`). */
  annotationColor?: string;
  /** Stroke width in points applied to new ink annotations. */
  annotationLineWidth?: number;
  /**
   * Default font family for new text annotations. Platform-specific:
   * - iOS: PostScript name (`"Georgia"`, `"Courier"`) or `undefined` for system font (San Francisco)
   * - Android: React Native / Expo font family name (`"Montserrat-Regular"`, `"serif"`) or `undefined` for default sans-serif
   * - Web: CSS font family (`"Georgia, serif"`) or `undefined` for `sans-serif`
   */
  annotationFontFamily?: string;
  /** Glyph or short string for the next stamp to place. Required for the `'stamp'` tool to place anything on tap. */
  stampText?: string;
  /** Side length, in PDF points, of the square bounding box for newly placed stamps. Defaults to 48. */
  stampSize?: number;
  /**
   * Fired when the visible page changes, including during ref navigation.
   * Updating `page` from this event can undo a precise landing on Android and web.
   */
  onPageChanged?: (event: {
    nativeEvent: { page: number; pageCount: number; pageWidth: number; pageHeight: number };
  }) => void;
  /**
   * Fired for a single tap on a page in view-only mode (`annotationMode="none"`). `page` is
   * zero-based and `point` uses visible-page PDF points (origin at the bottom-left).
   * Page turns, double-taps, drags, pinches, long presses, marker presses and supported PDF link
   * taps do not emit this event. Delivery may wait for the double-tap interval.
   */
  onPagePress?: (event: { nativeEvent: { page: number; point: AnnotationPoint } }) => void;
  /** Fired once the document has finished loading. */
  onLoadComplete?: (event: { nativeEvent: { pageCount: number } }) => void;
  /** Fired when the document fails to load. */
  onError?: (event: { nativeEvent: { message: string } }) => void;
  /** Fired after annotations are created or edited. `annotations` is a serialised {@link AnnotationsData} JSON string. */
  onAnnotationsChanged?: (event: { nativeEvent: { annotations: string } }) => void;
  /**
   * Optional async callback for the text annotation tool. When provided, this is called instead of
   * the native platform dialog (UIAlertController / AlertDialog) when the user taps to place a text
   * annotation. When editing an existing text annotation, `request.currentText` is populated and
   * `request.mode` is `'edit'`. Return the text string to create/update the annotation, or `null`
   * to cancel.
   */
  onTextInputRequested?: (request: TextInputRequest) => Promise<string | null>;
  style?: StyleProp<ViewStyle>;
};
