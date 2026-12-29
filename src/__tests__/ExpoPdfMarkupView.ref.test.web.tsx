import { requireNativeModule, requireNativeView } from 'expo';
import { act, createRef, type ReactNode } from 'react';
import { findNodeHandle } from 'react-native';

import type { ExpoPdfMarkupViewRef, TextInputRequest } from '../ExpoPdfMarkup.types';
import ExpoPdfMarkupView from '../ExpoPdfMarkupView.tsx';

type Root = { render(element: ReactNode): void; unmount(): void };
const { createRoot } = require('react-dom/client') as { createRoot(el: Element): Root };

jest.mock('react-native', () => ({ findNodeHandle: jest.fn() }));
jest.mock('react-native-web/dist/exports/findNodeHandle', () => jest.fn());
jest.mock('expo', () => {
  const view = jest.fn((props) => require('react').createElement('div', { ref: props.ref }));
  const module = {
    showPoint: jest.fn(),
    getPosition: jest.fn(),
    restorePosition: jest.fn(),
    provideTextInput: jest.fn(),
    pulseMarker: jest.fn(),
  };
  return { requireNativeView: () => view, requireNativeModule: () => module };
});

const nativeModule = requireNativeModule('ExpoPdfMarkup');
const nativeView = requireNativeView('ExpoPdfMarkup') as unknown as jest.Mock;
const describeDom = typeof document === 'undefined' ? describe.skip : describe;

describeDom('native view ref bridge', () => {
  let root: Root;
  let container: HTMLDivElement;

  beforeEach(() => {
    Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
    container = document.createElement('div');
    document.body.appendChild(container);
    root = createRoot(container);
    (findNodeHandle as jest.Mock).mockImplementation((view) => (view ? 42 : null));
  });

  afterEach(() => {
    act(() => root.unmount());
    container.remove();
  });

  it('passes exact moves to the mounted native view and preserves text input requests', async () => {
    const ref = createRef<ExpoPdfMarkupViewRef>();
    const request: TextInputRequest = { mode: 'create', page: 0, point: { x: 10, y: 20 } };
    const onTextInputRequested = jest.fn().mockResolvedValue('Note');
    act(() =>
      root.render(
        <ExpoPdfMarkupView
          source="file.pdf"
          ref={ref}
          onTextInputRequested={onTextInputRequested}
        />
      )
    );

    const options = { page: 1, point: { x: 55, y: 200 }, topInset: 30, animated: true };
    const position = { page: 1, point: { x: -10, y: 300 }, zoom: 2 };
    nativeModule.showPoint.mockResolvedValue(true);
    nativeModule.getPosition.mockResolvedValue(position);
    nativeModule.restorePosition.mockResolvedValue(false);
    await expect(ref.current?.showPoint(options)).resolves.toBe(true);
    expect(nativeModule.showPoint).toHaveBeenCalledWith(42, options);
    await expect(ref.current?.getPosition()).resolves.toEqual(position);
    expect(nativeModule.getPosition).toHaveBeenCalledWith(42);
    await expect(ref.current?.restorePosition(position)).resolves.toBe(false);
    expect(nativeModule.restorePosition).toHaveBeenCalledWith(42, position, {});

    const nativeProps = nativeView.mock.calls.at(-1)?.[0];
    expect(nativeProps.useJsTextDialog).toBe(true);
    await nativeProps.onTextInputRequested({ nativeEvent: request });
    expect(onTextInputRequested).toHaveBeenCalledWith(request);
    expect(nativeModule.provideTextInput).toHaveBeenCalledWith(42, 'Note');
  });

  it('sends marker props, events and pulse requests through the native bridge', async () => {
    const ref = createRef<ExpoPdfMarkupViewRef>();
    const markers = JSON.stringify({ version: 1, markers: [] });
    const onMarkerPress = jest.fn();
    const onMarkerMoved = jest.fn();
    act(() =>
      root.render(
        <ExpoPdfMarkupView
          source="file.pdf"
          ref={ref}
          markers={markers}
          onMarkerPress={onMarkerPress}
          onMarkerMoved={onMarkerMoved}
        />
      )
    );
    const props = nativeView.mock.calls.at(-1)?.[0];
    expect(props.markers).toBe(markers);
    const press = { nativeEvent: { id: 'target' } };
    const moved = { nativeEvent: { id: 'target', page: 1, point: { x: 42, y: 30 } } };
    props.onMarkerPress(press);
    props.onMarkerMoved(moved);
    expect(onMarkerPress).toHaveBeenCalledWith(press);
    expect(onMarkerMoved).toHaveBeenCalledWith(moved);
    await expect(ref.current?.pulseMarker('target')).resolves.toBeUndefined();
    expect(nativeModule.pulseMarker).toHaveBeenCalledWith(42, 'target');
  });

  it('returns unsuccessful results when the native view has no tag', async () => {
    const ref = createRef<ExpoPdfMarkupViewRef>();
    (findNodeHandle as jest.Mock).mockReturnValue(null);
    act(() => root.render(<ExpoPdfMarkupView source="file.pdf" ref={ref} />));
    const position = { page: 0, point: { x: 0, y: 0 }, zoom: 1 };
    await expect(ref.current?.showPoint(position)).resolves.toBe(false);
    await expect(ref.current?.getPosition()).resolves.toBeNull();
    await expect(ref.current?.restorePosition(position)).resolves.toBe(false);
    expect(nativeModule.showPoint).not.toHaveBeenCalled();
    expect(nativeModule.getPosition).not.toHaveBeenCalled();
    expect(nativeModule.restorePosition).not.toHaveBeenCalled();
    await expect(ref.current?.pulseMarker('target')).resolves.toBeUndefined();
    expect(nativeModule.pulseMarker).not.toHaveBeenCalled();
  });
});
