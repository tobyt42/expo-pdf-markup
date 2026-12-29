import { requireNativeModule, requireNativeView } from 'expo';
import * as React from 'react';
import { findNodeHandle } from 'react-native';

import type {
  ExpoPdfMarkupViewProps,
  ExpoPdfMarkupViewRef,
  RestorePositionOptions,
  ShowPointOptions,
  TextInputRequest,
  ViewPosition,
} from './ExpoPdfMarkup.types';

type NativeViewProps = Omit<ExpoPdfMarkupViewProps, 'onTextInputRequested' | 'ref'> & {
  useJsTextDialog?: boolean;
  onTextInputRequested?: (event: { nativeEvent: TextInputRequest }) => void;
};

const NativeView = requireNativeView('ExpoPdfMarkup') as React.ForwardRefExoticComponent<
  NativeViewProps & React.RefAttributes<unknown>
>;

const NativeModule = requireNativeModule<{
  showPoint(tag: number, options: ShowPointOptions): Promise<boolean>;
  getPosition(tag: number): Promise<ViewPosition | null>;
  restorePosition(
    tag: number,
    position: ViewPosition,
    options: RestorePositionOptions
  ): Promise<boolean>;
  pulseMarker(tag: number, id: string): Promise<void>;
  provideTextInput(tag: number, text: string | null): Promise<void>;
}>('ExpoPdfMarkup');

export default function ExpoPdfMarkupView({
  ref,
  onTextInputRequested,
  ...props
}: ExpoPdfMarkupViewProps) {
  const nativeRef = React.useRef<unknown>(null);

  const getViewTag = React.useCallback(
    () => findNodeHandle(nativeRef.current as Parameters<typeof findNodeHandle>[0]),
    []
  );

  React.useImperativeHandle(
    ref,
    (): ExpoPdfMarkupViewRef => ({
      async showPoint(options) {
        const tag = getViewTag();
        return tag == null ? false : NativeModule.showPoint(tag, options);
      },
      async pulseMarker(id) {
        const tag = getViewTag();
        if (tag != null) await NativeModule.pulseMarker(tag, id);
      },
      async getPosition() {
        const tag = getViewTag();
        return tag == null ? null : NativeModule.getPosition(tag);
      },
      async restorePosition(position, options = {}) {
        const tag = getViewTag();
        return tag == null ? false : NativeModule.restorePosition(tag, position, options);
      },
    }),
    [getViewTag]
  );

  const handleNativeTextInputRequested = React.useCallback(
    async (event: { nativeEvent: TextInputRequest }) => {
      if (!onTextInputRequested) return;
      const tag = getViewTag();
      if (tag == null) return;
      const text = await onTextInputRequested(event.nativeEvent);
      await NativeModule.provideTextInput(tag, text ?? null);
    },
    [getViewTag, onTextInputRequested]
  );

  return (
    <NativeView
      ref={nativeRef}
      {...props}
      useJsTextDialog={!!onTextInputRequested}
      onTextInputRequested={onTextInputRequested ? handleNativeTextInputRequested : undefined}
    />
  );
}
