import * as React from 'react';

import type { Marker } from '../ExpoPdfMarkup.types';
import { markerLayout } from './markers';
import { DARK_PAGE_BACKGROUND, darkPageCssColor } from './darkPages';
import type { PdfPageMeta } from './types';

export const markerPulseStyles = `
@keyframes expo-pdf-marker-pulse {
  0%, 100% { transform: scale(1); }
  50% { transform: scale(1.25); }
}
[data-pdf-marker-pulsing] [data-pdf-marker-circle] {
  animation: expo-pdf-marker-pulse 500ms ease-in-out 2;
  box-shadow: 0 0 0 3px #f0ad00;
}
@media (prefers-reduced-motion: reduce) {
  [data-pdf-marker-pulsing] [data-pdf-marker-circle] { animation: none; }
}`;

function contrastingColor(color: string): string {
  let normalized = color;
  if (!/^#/i.test(color)) {
    // Canvas resolves named and other CSS colours to an RGB representation in the browser.
    const ctx =
      typeof document === 'undefined' ? null : document.createElement('canvas').getContext('2d');
    if (ctx) {
      ctx.fillStyle = color;
      if (typeof ctx.fillStyle === 'string') normalized = ctx.fillStyle;
    }
  }
  let channels: number[];
  if (/^#[0-9a-f]{3,4}$/i.test(normalized)) {
    channels = [...normalized.slice(1, 4)].map((digit) => parseInt(digit.repeat(2), 16));
  } else if (/^#[0-9a-f]{6}([0-9a-f]{2})?$/i.test(normalized)) {
    channels = [1, 3, 5].map((start) => parseInt(normalized.slice(start, start + 2), 16));
  } else {
    channels =
      normalized
        .match(/\d+(?:\.\d+)?/g)
        ?.slice(0, 3)
        .map(Number) ?? [];
  }
  if (channels.length !== 3) return '#fff';
  const [r, g, b] = channels.map((channel) => {
    const s = channel / 255;
    return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  });
  const luminance = 0.2126 * r! + 0.7152 * g! + 0.0722 * b!;
  return luminance > 0.179 ? '#000' : '#fff';
}

function MarkerGlyph({ marker, color }: { marker: Marker; color: string }) {
  if (!marker.icon) return marker.text ?? null;
  const path =
    marker.icon === 'arrow-back'
      ? 'M25 50H75 M47 28L25 50L47 72'
      : marker.icon === 'arrow-forward'
        ? 'M25 50H75 M53 28L75 50L53 72'
        : 'M32 76V24H73L62 43L73 61H32';
  return (
    <svg aria-hidden="true" viewBox="0 0 100 100" width="100%" height="100%" fill="none">
      <path d={path} stroke={color} strokeWidth="8" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

type MarkerLayerProps = {
  markers: Marker[];
  meta: PdfPageMeta;
  zoomLevel: number;
  keyboardEnabled: boolean;
  darkPages: boolean;
  pulsing: ReadonlySet<string>;
  onPress: (id: string) => void;
};

function MarkerView({
  marker,
  meta,
  zoomLevel,
  keyboardEnabled,
  darkPages,
  pulsing,
  onPress,
}: Omit<MarkerLayerProps, 'markers'> & { marker: Marker }) {
  const { circle, touch, label, fontSize } = markerLayout(marker, meta, meta.scale * zoomLevel);
  const { scale } = meta;
  const filled = marker.variant !== 'outlined';
  const color = React.useMemo(
    () => (darkPages ? darkPageCssColor(marker.color) : marker.color),
    [darkPages, marker.color]
  );
  const background = darkPages ? DARK_PAGE_BACKGROUND : '#fff';
  const glyphColor = React.useMemo(
    () => (filled ? contrastingColor(color) : color),
    [filled, color]
  );
  const buttonRef = React.useRef<HTMLButtonElement>(null);
  React.useLayoutEffect(() => {
    if (!keyboardEnabled && document.activeElement === buttonRef.current) buttonRef.current?.blur();
  }, [keyboardEnabled]);
  const labelName = marker.accessibilityLabel ?? marker.label ?? marker.text ?? marker.id;
  const positioned = (rect: {
    x: number;
    y: number;
    width: number;
    height: number;
  }): React.CSSProperties => ({
    position: 'absolute',
    left: (rect.x - touch.x) * scale,
    top: (rect.y - touch.y) * scale,
    width: rect.width * scale,
    height: rect.height * scale,
  });
  const wrapperStyle: React.CSSProperties = {
    position: 'absolute',
    left: touch.x * scale,
    top: touch.y * scale,
    width: touch.width * scale,
    height: touch.height * scale,
    overflow: 'visible',
    padding: 0,
    border: 0,
    background: 'transparent',
    opacity: marker.opacity,
    pointerEvents: marker.movable || marker.pressable ? 'auto' : 'none',
    touchAction: marker.movable ? 'none' : marker.pressable ? 'manipulation' : undefined,
    cursor: marker.movable ? 'grab' : marker.pressable ? 'pointer' : undefined,
  };
  const contents = (
    <>
      <span
        aria-hidden="true"
        data-pdf-marker-circle=""
        style={{
          ...positioned(circle),
          borderRadius: '50%',
          boxSizing: 'border-box',
          backgroundColor: filled ? color : background,
          border: filled ? undefined : `${2 * scale}px solid ${color}`,
          outline: marker.selected ? `${2 * scale}px solid ${color}` : undefined,
          outlineOffset: marker.selected ? 2 * scale : undefined,
          display: 'flex',
          justifyContent: 'center',
          alignItems: 'center',
          color: glyphColor,
          font: `bold ${circle.width * (Array.from(marker.text ?? '').length > 2 ? 0.32 : 0.45) * scale}px sans-serif`,
          clipPath: `inset(${-circle.y * scale}px ${(circle.x + circle.width - meta.pdfWidth) * scale}px ${(circle.y + circle.height - meta.pdfHeight) * scale}px ${-circle.x * scale}px)`,
          pointerEvents: 'none',
          userSelect: 'none',
        }}
      >
        <MarkerGlyph marker={marker} color={glyphColor} />
      </span>
      {label && (
        <span
          aria-hidden="true"
          style={{
            ...positioned(label),
            boxSizing: 'border-box',
            borderRadius: 2 * scale,
            paddingInline: 2 * scale,
            backgroundColor: background,
            color,
            font: `bold ${fontSize * scale}px/${label.height * scale}px sans-serif`,
            textAlign: 'center',
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            pointerEvents: marker.movable || marker.pressable ? 'auto' : 'none',
            touchAction: marker.movable ? 'none' : marker.pressable ? 'manipulation' : undefined,
            userSelect: 'none',
          }}
        >
          {marker.label}
        </span>
      )}
    </>
  );
  const attributes = {
    'data-pdf-marker': marker.id,
    'data-pdf-marker-pulsing': pulsing.has(marker.id) ? '' : undefined,
    style: wrapperStyle,
  };
  if (marker.pressable) {
    return (
      <button
        ref={buttonRef}
        {...attributes}
        type="button"
        aria-label={labelName}
        tabIndex={keyboardEnabled ? 0 : -1}
        onKeyDown={(event) => {
          if (event.key !== 'Enter' && event.key !== ' ') return;
          event.preventDefault();
          event.stopPropagation();
          if (!event.repeat) onPress(marker.id);
        }}
        onClick={(event) => {
          // Pointer presses are handled centrally, including overlapping hit targets. Screen
          // readers and the native button's programmatic activation produce a zero-detail click.
          if (event.detail === 0) onPress(marker.id);
        }}
      >
        {contents}
      </button>
    );
  }
  return (
    <div
      {...attributes}
      role={marker.accessibilityLabel ? 'img' : undefined}
      aria-label={marker.accessibilityLabel}
      aria-hidden={marker.accessibilityLabel ? undefined : true}
    >
      {contents}
    </div>
  );
}

export function MarkerLayer({ markers, ...props }: MarkerLayerProps) {
  if (markers.length === 0) return null;
  // DOM order is the screen reader and keyboard reading order, independent of input order.
  const ordered = [...markers].sort((a, b) => b.point.y - a.point.y || a.point.x - b.point.x);
  return (
    <div data-pdf-layer="markers" style={{ position: 'absolute', inset: 0, pointerEvents: 'none' }}>
      {ordered.map((marker) => (
        <MarkerView key={marker.id} marker={marker} {...props} />
      ))}
    </div>
  );
}
