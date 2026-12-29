import { requireNativeModule, requireNativeView } from 'expo';
import * as React from 'react';
import { findNodeHandle } from 'react-native';

import type {
  ExpoPdfMarkupViewProps,
  ExpoPdfMarkupViewRef,
  TextInputRequest,
} from './ExpoPdfMarkup.types';

type NativeViewProps = Omit<ExpoPdfMarkupViewProps, 'onTextInputRequested' | 'ref'> & {
  useJsTextDialog?: boolean;
  onTextInputRequested?: (event: { nativeEvent: TextInputRequest }) => void;
};

const NativeView = requireNativeView('ExpoPdfMarkup') as React.ForwardRefExoticComponent<
  NativeViewProps & React.RefAttributes<unknown>
>;

const NativeModule = requireNativeModule('ExpoPdfMarkup');

export default function ExpoPdfMarkupView({
  ref,
  onTextInputRequested,
  ...props
}: ExpoPdfMarkupViewProps) {
  const nativeRef = React.useRef<unknown>(null);

  const getViewTag = () =>
    findNodeHandle(nativeRef.current as Parameters<typeof findNodeHandle>[0]);

  React.useImperativeHandle(ref, (): ExpoPdfMarkupViewRef => ({
    async showPoint(options) {
      const tag = getViewTag();
      return tag == null ? false : NativeModule.showPoint(tag, options);
    },
    async getPosition() {
      const tag = getViewTag();
      return tag == null ? null : NativeModule.getPosition(tag);
    },
    async restorePosition(position, options = {}) {
      const tag = getViewTag();
      return tag == null ? false : NativeModule.restorePosition(tag, position, options);
    },
  }));

  const handleNativeTextInputRequested = React.useCallback(
    async (event: { nativeEvent: TextInputRequest }) => {
      if (!onTextInputRequested) return;
      const tag = findNodeHandle(nativeRef.current as Parameters<typeof findNodeHandle>[0]);
      if (tag == null) return;
      const text = await onTextInputRequested(event.nativeEvent);
      await NativeModule.provideTextInput(tag, text ?? null);
    },
    [onTextInputRequested]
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
