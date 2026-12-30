import {
  parseAnnotations,
  type AnnotationMode,
  type AnnotationsData,
} from '@tobyt/expo-pdf-markup';
import { Asset } from 'expo-asset';
import { useFonts } from 'expo-font';
import { useEffect, useState } from 'react';
import { View } from 'react-native';
import { SafeAreaProvider } from 'react-native-safe-area-context';

import AnnotationsScreen from './screens/AnnotationsScreen';
import PdfScreen, { type SampleDocument } from './screens/PdfScreen';

const EMPTY_ANNOTATIONS = JSON.stringify({ version: 1, annotations: [] });

const READ_ONLY_SAMPLE: AnnotationsData = {
  version: 1,
  annotations: [
    {
      id: 'sample-ink',
      type: 'ink',
      page: 0,
      color: '#CC0000',
      lineWidth: 12,
      paths: [
        [
          { x: 60, y: 650 },
          { x: 400, y: 650 },
        ],
      ],
    },
    {
      id: 'sample-highlight',
      type: 'highlight',
      page: 0,
      color: '#FFFF00',
      alpha: 0.4,
      bounds: { x: 60, y: 590, width: 140, height: 28 },
    },
    {
      id: 'sample-underline',
      type: 'underline',
      page: 0,
      color: '#008800',
      bounds: { x: 220, y: 590, width: 140, height: 28 },
    },
    {
      id: 'sample-text',
      type: 'text',
      page: 0,
      color: '#0000CC',
      bounds: { x: 60, y: 520, width: 180, height: 42 },
      contents: 'Sample text',
      fontSize: 24,
    },
    {
      id: 'sample-emoji',
      type: 'stamp',
      page: 0,
      color: '#000000',
      bounds: { x: 270, y: 512, width: 48, height: 48 },
      text: '🎵',
    },
  ],
};

// Isolated wide strokes let the browser and native example check their displayed colours.
const DARK_PAGE_SAMPLE: AnnotationsData = {
  version: 1,
  annotations: ['#000000', '#4A126A', '#A9CDEF'].map((color, i) => ({
    id: `dark-page-stroke-${i}`,
    type: 'ink',
    page: 0,
    color,
    lineWidth: 18,
    paths: [
      [
        { x: 80 + i * 160, y: 540 },
        { x: 180 + i * 160, y: 540 },
      ],
    ],
  })),
};

// Book controls: scripts/generate_sample_pdfs.py.
// Annotation controls: scripts/generate_annotation_pdfs.py.
const DOCUMENTS: (SampleDocument & { module: number })[] = [
  { id: 'test', label: 'Test (2 pages)', module: require('./assets/test.pdf') },
  { id: 'book', label: 'Book sample (6 pages)', module: require('./assets/book-sample.pdf') },
  { id: 'single', label: 'Single page', module: require('./assets/single-page.pdf') },
  { id: 'dark-pages', label: 'Dark pages regression', module: require('./assets/dark-pages.pdf') },
  {
    id: 'annotation-scan',
    label: 'Scan regression (6 pages)',
    module: require('./assets/annotation-scan-regression.pdf'),
  },
  {
    id: 'annotation-text',
    label: 'Text regression (4 pages)',
    module: require('./assets/annotation-text-regression.pdf'),
  },
];

type ScreenName = 'pdf' | 'annotations';

export default function App() {
  const [fontsLoaded] = useFonts({
    'Montserrat-Regular': require('./assets/fonts/Montserrat-Regular.ttf'),
    'Montserrat-Medium': require('./assets/fonts/Montserrat-Medium.ttf'),
  });
  const [documentId, setDocumentId] = useState(DOCUMENTS[0]!.id);
  const [pdfPath, setPdfPath] = useState<string | null>(null);
  const [annotationMode, setAnnotationMode] = useState<AnnotationMode>('none');
  const [annotationColor, setAnnotationColor] = useState('#FF0000');
  const [annotations, setAnnotations] = useState(EMPTY_ANNOTATIONS);
  const [readOnlyAnnotations, setReadOnlyAnnotations] = useState(EMPTY_ANNOTATIONS);
  const [readOnlyAnnotationsOpacity, setReadOnlyAnnotationsOpacity] = useState(1);
  const hasReadOnlyAnnotations = parseAnnotations(readOnlyAnnotations).annotations.length > 0;

  const [stack, setStack] = useState<ScreenName[]>(['pdf']);
  const push = (name: ScreenName) => setStack((s) => [...s, name]);
  const pop = () => setStack((s) => s.slice(0, -1));
  const currentScreen = stack[stack.length - 1];

  useEffect(() => {
    let cancelled = false;
    async function preparePdf() {
      const document = DOCUMENTS.find((d) => d.id === documentId) ?? DOCUMENTS[0]!;
      const asset = Asset.fromModule(document.module);
      await asset.downloadAsync();
      if (!cancelled && asset.localUri) {
        setPdfPath(asset.localUri.replace('file://', ''));
      }
    }
    preparePdf();
    return () => {
      cancelled = true;
    };
  }, [documentId]);

  const changeDocument = (id: string) => {
    if (id === documentId) return;
    // Annotations belong to a document, so the new one starts with none.
    setAnnotations(EMPTY_ANNOTATIONS);
    setReadOnlyAnnotations(EMPTY_ANNOTATIONS);
    setPdfPath(null);
    setDocumentId(id);
  };

  return (
    <SafeAreaProvider>
      <View style={{ flex: 1, display: currentScreen === 'pdf' ? 'flex' : 'none' }}>
        <PdfScreen
          pdfPath={pdfPath}
          fontsLoaded={fontsLoaded}
          documents={DOCUMENTS}
          documentId={documentId}
          onDocumentChange={changeDocument}
          annotations={annotations}
          readOnlyAnnotations={readOnlyAnnotations}
          readOnlyAnnotationsOpacity={readOnlyAnnotationsOpacity}
          hasReadOnlyAnnotations={hasReadOnlyAnnotations}
          onToggleReadOnlySample={() =>
            setReadOnlyAnnotations(
              hasReadOnlyAnnotations
                ? EMPTY_ANNOTATIONS
                : JSON.stringify(documentId === 'dark-pages' ? DARK_PAGE_SAMPLE : READ_ONLY_SAMPLE)
            )
          }
          onSwapAnnotationLayers={() => {
            setAnnotations(readOnlyAnnotations);
            setReadOnlyAnnotations(annotations);
          }}
          onToggleReadOnlyOpacity={() =>
            setReadOnlyAnnotationsOpacity((value) => (value === 1 ? 0.3 : 1))
          }
          annotationMode={annotationMode}
          annotationColor={annotationColor}
          onAnnotationsChanged={setAnnotations}
          onAnnotationModeChange={setAnnotationMode}
          onAnnotationColorChange={setAnnotationColor}
          onClearAnnotations={() => setAnnotations(EMPTY_ANNOTATIONS)}
          onNavigateToAnnotations={() => push('annotations')}
        />
      </View>
      <View style={{ flex: 1, display: currentScreen === 'annotations' ? 'flex' : 'none' }}>
        <AnnotationsScreen
          annotations={annotations}
          onClearAnnotations={() => setAnnotations(EMPTY_ANNOTATIONS)}
          onGoBack={pop}
        />
      </View>
    </SafeAreaProvider>
  );
}
