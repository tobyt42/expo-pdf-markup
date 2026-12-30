import { darkPageAnnotationColor, ExpoPdfMarkupView } from '@tobyt/expo-pdf-markup';
import type {
  AnnotationMode,
  AnnotationPoint,
  DisplayMode,
  ExpoPdfMarkupViewRef,
  Marker,
  MarkersData,
  StampDefinition,
  TextInputRequest,
  ViewPosition,
} from '@tobyt/expo-pdf-markup';
import { useRef, useState } from 'react';
import {
  Modal,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Switch,
  Text,
  TextInput,
  View,
} from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

const MODES: { label: string; mode: AnnotationMode }[] = [
  { label: 'View', mode: 'none' },
  { label: 'Ink', mode: 'ink' },
  { label: 'Highlight', mode: 'highlight' },
  { label: 'Underline', mode: 'underline' },
  { label: 'Text', mode: 'text' },
  { label: 'Stamp', mode: 'stamp' },
  { label: 'Move', mode: 'move' },
  { label: 'Eraser', mode: 'eraser' },
];

const COLORS = [
  { label: 'Black', value: '#000000' },
  { label: 'Red', value: '#FF0000' },
  { label: 'Blue', value: '#0000FF' },
  { label: 'Yellow', value: '#FFFF00' },
  { label: 'Green', value: '#00CC00' },
  { label: 'Purple', value: '#4A126A' },
  { label: 'Light blue', value: '#A9CDEF' },
];

const STAMPS: StampDefinition[] = [
  { id: 'breath', label: 'Breath Mark', text: '’' },
  { id: 'note', label: 'Note', text: '♪' },
  { id: 'star', label: 'Star', text: '★' },
  { id: 'emoji', label: 'Emoji', text: '🎵' },
  { id: 'forte', label: 'Forte', text: 'f' },
  { id: 'crescendo', label: 'Crescendo', text: '<' },
];

export type SampleDocument = { id: string; label: string };

type PageReadout = { page: number; pageCount: number };

type Props = {
  pdfPath: string | null;
  fontsLoaded: boolean;
  documents: SampleDocument[];
  documentId: string;
  onDocumentChange: (id: string) => void;
  annotations: string;
  readOnlyAnnotations: string;
  readOnlyAnnotationsOpacity: number;
  hasReadOnlyAnnotations: boolean;
  onToggleReadOnlySample: () => void;
  onSwapAnnotationLayers: () => void;
  onToggleReadOnlyOpacity: () => void;
  annotationMode: AnnotationMode;
  annotationColor: string;
  onAnnotationsChanged: (annotations: string) => void;
  onAnnotationModeChange: (mode: AnnotationMode) => void;
  onAnnotationColorChange: (color: string) => void;
  onClearAnnotations: () => void;
  onNavigateToAnnotations: () => void;
};

export default function PdfScreen({
  pdfPath,
  fontsLoaded,
  documents,
  documentId,
  onDocumentChange,
  annotations,
  readOnlyAnnotations,
  readOnlyAnnotationsOpacity,
  hasReadOnlyAnnotations,
  onToggleReadOnlySample,
  onSwapAnnotationLayers,
  onToggleReadOnlyOpacity,
  annotationMode,
  annotationColor,
  onAnnotationsChanged,
  onAnnotationModeChange,
  onAnnotationColorChange,
  onClearAnnotations,
  onNavigateToAnnotations,
}: Props) {
  const [textDialogVisible, setTextDialogVisible] = useState(false);
  const [textRequest, setTextRequest] = useState<TextInputRequest | null>(null);
  const [textInput, setTextInput] = useState('');
  const resolveRef = useRef<((text: string | null) => void) | null>(null);

  const [armedStamp, setArmedStamp] = useState<StampDefinition | null>(null);

  const [displayMode, setDisplayMode] = useState<DisplayMode>('continuous');
  const [darkPages, setDarkPages] = useState(false);
  const darkSwatches =
    darkPages && (Platform.OS !== 'ios' || parseInt(String(Platform.Version), 10) >= 16);
  const [pageReadout, setPageReadout] = useState<PageReadout | null>(null);
  const [edgeTapsTurnPages, setEdgeTapsTurnPages] = useState(true);
  const [pagePress, setPagePress] = useState<{ page: number; point: AnnotationPoint } | null>(null);

  const [markers, setMarkers] = useState<Marker[]>([]);
  const [placingMarker, setPlacingMarker] = useState(false);
  const markerNumber = useRef(0);
  const markerData: MarkersData = { version: 1, markers };

  const pdfRef = useRef<ExpoPdfMarkupViewRef>(null);
  const [previousPosition, setPreviousPosition] = useState<ViewPosition | null>(null);

  const jumpToPoint = async () => {
    const view = pdfRef.current;
    if (!view || !pageReadout) return;
    const previous = await view.getPosition();
    const moved = await view.showPoint({
      page: Math.min(1, pageReadout.pageCount - 1),
      point: { x: 100, y: 300 },
      topInset: 24,
    });
    if (moved) setPreviousPosition(previous);
  };

  const handleMarkerPress = async (id: string) => {
    if (annotationMode === 'eraser') {
      setMarkers((current) => current.filter((marker) => marker.id !== id));
      return;
    }
    const target = markers.find(
      (marker) => marker.id === (id === 'link-forward' ? 'link-back' : 'link-forward')
    );
    const view = pdfRef.current;
    if (!target || !view) return;
    const previous = await view.getPosition();
    if (await view.showPoint({ page: target.page, point: target.point, topInset: 48 })) {
      setPreviousPosition(previous);
      await view.pulseMarker(target.id);
    }
  };

  const handlePagePress = (press: { page: number; point: AnnotationPoint }) => {
    setPagePress(press);
    if (!placingMarker) return;
    const id = `placed-${++markerNumber.current}`;
    setMarkers((current) => [
      ...current,
      {
        ...press,
        id,
        color: '#A23A26',
        icon: 'flag',
        movable: true,
        pressable: true,
        accessibilityLabel: 'Placed marker',
        label: 'Link to start',
      },
    ]);
    setPlacingMarker(false);
  };

  const returnToPosition = async () => {
    if (previousPosition && (await pdfRef.current?.restorePosition(previousPosition))) {
      setPreviousPosition(null);
    }
  };

  const changeDocument = (id: string) => {
    setPageReadout(null);
    setPagePress(null);
    setPreviousPosition(null);
    setMarkers([]);
    setPlacingMarker(false);
    onDocumentChange(id);
  };

  const handleTextInputRequested = (request: TextInputRequest): Promise<string | null> => {
    setTextRequest(request);
    setTextInput(request.currentText ?? '');
    setTextDialogVisible(true);
    return new Promise((resolve) => {
      resolveRef.current = resolve;
    });
  };

  const submitText = () => {
    setTextDialogVisible(false);
    setTextRequest(null);
    resolveRef.current?.(textInput.trim() || null);
    resolveRef.current = null;
  };

  const cancelText = () => {
    setTextDialogVisible(false);
    setTextRequest(null);
    resolveRef.current?.(null);
    resolveRef.current = null;
  };

  return (
    <SafeAreaView style={styles.container}>
      {!pdfPath || !fontsLoaded ? (
        <Text style={styles.loading}>Loading PDF...</Text>
      ) : (
        <ExpoPdfMarkupView
          ref={pdfRef}
          source={pdfPath}
          displayMode={displayMode}
          darkPages={darkPages}
          edgeTapsTurnPages={edgeTapsTurnPages}
          onPagePress={({ nativeEvent }) => handlePagePress(nativeEvent)}
          markers={JSON.stringify(markerData)}
          onMarkerPress={({ nativeEvent }) => void handleMarkerPress(nativeEvent.id)}
          onMarkerMoved={({ nativeEvent }) =>
            setMarkers((current) =>
              current.map((marker) =>
                marker.id === nativeEvent.id ? { ...marker, ...nativeEvent } : marker
              )
            )
          }
          style={styles.pdf}
          annotations={annotations}
          readOnlyAnnotations={readOnlyAnnotations}
          readOnlyAnnotationsOpacity={readOnlyAnnotationsOpacity}
          annotationMode={annotationMode}
          annotationColor={annotationColor}
          annotationLineWidth={3}
          annotationFontFamily="Montserrat-Regular"
          stampText={armedStamp?.text}
          stampSize={48}
          onTextInputRequested={handleTextInputRequested}
          onLoadComplete={({ nativeEvent: { pageCount } }) => {
            console.log(`PDF loaded: ${pageCount} pages`);
            setMarkers([
              {
                id: 'link-forward',
                page: 0,
                point: { x: 100, y: 300 },
                color: '#215E9E',
                icon: 'arrow-forward',
                label: 'Go to target',
                pressable: true,
                movable: true,
                accessibilityLabel: 'Go to target marker',
              },
              {
                id: 'link-back',
                page: Math.min(1, pageCount - 1),
                point: { x: 180, y: 400 },
                color: documentId === 'dark-pages' ? 'rgb(33, 94, 158)' : '#215E9E',
                variant: 'outlined',
                icon: 'arrow-back',
                label: 'Go to start',
                pressable: true,
                movable: true,
                accessibilityLabel: 'Go to start marker',
              },
            ]);
          }}
          onPageChanged={({ nativeEvent: { page, pageCount } }) => {
            console.log(`Page ${page + 1} of ${pageCount}`);
            setPageReadout({ page, pageCount });
          }}
          onError={({ nativeEvent: { message } }) => console.error(`PDF error: ${message}`)}
          onAnnotationsChanged={({ nativeEvent }) => onAnnotationsChanged(nativeEvent.annotations)}
        />
      )}

      <View style={styles.toolbar}>
        <ScrollView horizontal showsHorizontalScrollIndicator={false} style={styles.toolbarRow}>
          {documents.map(({ id, label }) => (
            <Pressable
              key={id}
              style={[styles.button, documentId === id && styles.buttonActive]}
              onPress={() => changeDocument(id)}
            >
              <Text style={[styles.buttonText, documentId === id && styles.buttonTextActive]}>
                {label}
              </Text>
            </Pressable>
          ))}
        </ScrollView>

        <View style={[styles.toolbarRow, styles.displayRow]}>
          <Text style={styles.buttonText}>Book mode</Text>
          <Switch
            value={displayMode === 'book'}
            onValueChange={(on) => setDisplayMode(on ? 'book' : 'continuous')}
          />
          <Text style={styles.readout} testID="page-readout">
            {pageReadout
              ? `Page ${pageReadout.page + 1} of ${pageReadout.pageCount} (page: ${pageReadout.page})`
              : 'No onPageChanged yet'}
          </Text>
        </View>

        <View style={[styles.toolbarRow, styles.displayRow]}>
          <Text style={styles.buttonText}>Dark pages</Text>
          <Switch accessibilityLabel="Dark pages" value={darkPages} onValueChange={setDarkPages} />
        </View>
        <View style={[styles.toolbarRow, styles.displayRow]}>
          <Text style={styles.buttonText}>Edge taps turn pages</Text>
          <Switch value={edgeTapsTurnPages} onValueChange={setEdgeTapsTurnPages} />
        </View>
        <Text style={styles.readout} testID="page-press-readout">
          {pagePress
            ? `Tapped page ${pagePress.page + 1} at (${pagePress.point.x.toFixed(1)}, ${pagePress.point.y.toFixed(1)})`
            : 'Tap a page in View mode'}
        </Text>
        <View style={styles.toolbarRow}>
          <Pressable style={styles.button} disabled={!pageReadout} onPress={jumpToPoint}>
            <Text style={styles.buttonText}>Jump to point</Text>
          </Pressable>
          <Pressable style={styles.button} disabled={!previousPosition} onPress={returnToPosition}>
            <Text style={styles.buttonText}>Back to position</Text>
          </Pressable>
        </View>

        <View style={styles.toolbarRow}>
          <Pressable
            style={[styles.button, placingMarker && styles.buttonActive]}
            onPress={() => {
              setPlacingMarker((active) => !active);
              onAnnotationModeChange('none');
            }}
          >
            <Text style={styles.buttonText}>
              {placingMarker ? 'Tap page to place' : 'Place marker'}
            </Text>
          </Pressable>
          <Pressable style={styles.button} onPress={() => setMarkers([])}>
            <Text style={styles.buttonText}>Clear markers</Text>
          </Pressable>
        </View>

        <ScrollView horizontal showsHorizontalScrollIndicator={false} style={styles.toolbarRow}>
          <Pressable style={styles.button} onPress={onToggleReadOnlySample}>
            <Text style={styles.buttonText}>
              {hasReadOnlyAnnotations ? 'Clear read-only' : 'Show read-only sample'}
            </Text>
          </Pressable>
          <Pressable style={styles.button} onPress={onSwapAnnotationLayers}>
            <Text style={styles.buttonText}>Swap layers</Text>
          </Pressable>
          <Pressable style={styles.button} onPress={onToggleReadOnlyOpacity}>
            <Text style={styles.buttonText}>
              Read-only {Math.round(readOnlyAnnotationsOpacity * 100)}%
            </Text>
          </Pressable>
        </ScrollView>

        <ScrollView horizontal showsHorizontalScrollIndicator={false} style={styles.toolbarRow}>
          {MODES.map(({ label, mode }) => (
            <Pressable
              key={mode}
              style={[styles.button, annotationMode === mode && styles.buttonActive]}
              onPress={() => onAnnotationModeChange(mode)}
            >
              <Text style={[styles.buttonText, annotationMode === mode && styles.buttonTextActive]}>
                {label}
              </Text>
            </Pressable>
          ))}
        </ScrollView>

        {annotationMode === 'stamp' && (
          <ScrollView horizontal showsHorizontalScrollIndicator={false} style={styles.toolbarRow}>
            {STAMPS.map((stamp) => (
              <Pressable
                key={stamp.id}
                style={[styles.button, armedStamp?.id === stamp.id && styles.buttonActive]}
                onPress={() => setArmedStamp(stamp)}
              >
                <Text
                  style={[
                    styles.buttonText,
                    armedStamp?.id === stamp.id && styles.buttonTextActive,
                  ]}
                >
                  {stamp.text} {stamp.label}
                </Text>
              </Pressable>
            ))}
          </ScrollView>
        )}

        <ScrollView horizontal showsHorizontalScrollIndicator={false} style={styles.toolbarRow}>
          {COLORS.map(({ label, value }) => (
            <Pressable
              key={value}
              style={[
                styles.colorButton,
                { backgroundColor: darkSwatches ? darkPageAnnotationColor(value) : value },
                annotationColor === value && styles.colorButtonActive,
              ]}
              onPress={() => onAnnotationColorChange(value)}
            >
              <Text style={styles.colorLabel}>{label}</Text>
            </Pressable>
          ))}

          <Pressable style={[styles.button, styles.clearButton]} onPress={onClearAnnotations}>
            <Text style={styles.buttonText}>Clear All</Text>
          </Pressable>

          <Pressable
            style={[styles.button, styles.annotationsButton]}
            onPress={onNavigateToAnnotations}
          >
            <Text style={styles.buttonText}>Annotations</Text>
          </Pressable>
        </ScrollView>
      </View>

      <Modal visible={textDialogVisible} transparent animationType="fade">
        <View style={styles.modalOverlay}>
          <View style={styles.modalCard}>
            <Text style={styles.modalTitle}>
              {textRequest?.mode === 'edit' ? 'Edit Text' : 'Add Text'}
            </Text>
            <TextInput
              style={styles.modalInput}
              placeholder="Enter annotation text…"
              placeholderTextColor="#888"
              value={textInput}
              onChangeText={setTextInput}
              autoFocus
              onSubmitEditing={submitText}
              returnKeyType="done"
            />
            <View style={styles.modalActions}>
              <Pressable style={styles.modalCancel} onPress={cancelText}>
                <Text style={styles.modalCancelText}>Cancel</Text>
              </Pressable>
              <Pressable style={styles.modalConfirm} onPress={submitText}>
                <Text style={styles.modalConfirmText}>
                  {textRequest?.mode === 'edit' ? 'Update' : 'Add'}
                </Text>
              </Pressable>
            </View>
          </View>
        </View>
      </Modal>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
    backgroundColor: '#333',
  },
  loading: {
    color: '#fff',
    textAlign: 'center',
    marginTop: 100,
  },
  pdf: {
    flex: 1,
  },
  toolbar: {
    backgroundColor: '#222',
    paddingVertical: 8,
    paddingHorizontal: 8,
    gap: 6,
  },
  toolbarRow: {
    flexDirection: 'row',
  },
  displayRow: {
    alignItems: 'center',
    gap: 8,
  },
  readout: {
    color: '#ccc',
    fontSize: 12,
    fontVariant: ['tabular-nums'],
    flexShrink: 1,
  },
  button: {
    paddingHorizontal: 12,
    paddingVertical: 8,
    borderRadius: 6,
    backgroundColor: '#444',
    marginRight: 6,
  },
  buttonActive: {
    backgroundColor: '#0A84FF',
  },
  buttonText: {
    color: '#ccc',
    fontSize: 13,
    fontWeight: '600',
  },
  buttonTextActive: {
    color: '#fff',
  },
  colorButton: {
    width: 36,
    height: 36,
    borderRadius: 18,
    marginRight: 8,
    justifyContent: 'center',
    alignItems: 'center',
    borderWidth: 2,
    borderColor: 'transparent',
  },
  colorButtonActive: {
    borderColor: '#fff',
  },
  colorLabel: {
    fontSize: 8,
    color: '#fff',
    fontWeight: '700',
    textShadowColor: '#000',
    textShadowOffset: { width: 0, height: 1 },
    textShadowRadius: 2,
  },
  clearButton: {
    backgroundColor: '#8B0000',
    marginLeft: 'auto',
  },
  annotationsButton: {
    backgroundColor: '#1a5a1a',
    marginLeft: 6,
  },
  // Modal
  modalOverlay: {
    flex: 1,
    backgroundColor: 'rgba(0,0,0,0.55)',
    justifyContent: 'center',
    alignItems: 'center',
    padding: 32,
  },
  modalCard: {
    backgroundColor: '#1e1e1e',
    borderRadius: 14,
    padding: 20,
    width: '100%',
    maxWidth: 360,
    gap: 16,
  },
  modalTitle: {
    color: '#fff',
    fontSize: 17,
    fontWeight: '700',
  },
  modalInput: {
    backgroundColor: '#2c2c2e',
    color: '#fff',
    borderRadius: 8,
    paddingHorizontal: 12,
    paddingVertical: 10,
    fontSize: 15,
  },
  modalActions: {
    flexDirection: 'row',
    justifyContent: 'flex-end',
    gap: 10,
  },
  modalCancel: {
    paddingHorizontal: 16,
    paddingVertical: 9,
    borderRadius: 8,
    backgroundColor: '#3a3a3c',
  },
  modalCancelText: {
    color: '#ccc',
    fontWeight: '600',
    fontSize: 14,
  },
  modalConfirm: {
    paddingHorizontal: 16,
    paddingVertical: 9,
    borderRadius: 8,
    backgroundColor: '#0A84FF',
  },
  modalConfirmText: {
    color: '#fff',
    fontWeight: '700',
    fontSize: 14,
  },
});
