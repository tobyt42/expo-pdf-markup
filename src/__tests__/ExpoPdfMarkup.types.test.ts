import { createRef } from 'react';

import type { ExpoPdfMarkupViewProps, ExpoPdfMarkupViewRef, ViewPosition } from '../index';

/**
 * Type-level tests — these validate at compile time. If the file compiles, the tests pass.
 */

function accept(_props: ExpoPdfMarkupViewProps) {
  // no-op, used only for type checking
}

it('compiles with valid and invalid prop combinations', () => {
  // source is required
  // @ts-expect-error: source is missing
  accept({});

  // Valid minimal props
  accept({ source: 'test.pdf' });

  // Valid full props with callbacks
  accept({
    source: 'test.pdf',
    page: 1,
    onPageChanged: (_e) => {},
    onLoadComplete: (_e) => {},
    onError: (_e) => {},
    style: { flex: 1 },
  });

  expect(true).toBe(true);
});

it('passes text input request context to onTextInputRequested', () => {
  accept({
    source: 'test.pdf',
    onTextInputRequested: async (request) => {
      if (request.mode === 'edit') {
        return request.currentText ?? null;
      }

      return String(request.page);
    },
  });

  expect(true).toBe(true);
});

it('accepts the continuous and book display modes only', () => {
  // displayMode is optional (defaults to 'continuous')
  accept({ source: 'test.pdf' });
  accept({ source: 'test.pdf', displayMode: 'continuous' });
  accept({ source: 'test.pdf', displayMode: 'book' });

  // @ts-expect-error: only 'continuous' and 'book' are valid display modes
  accept({ source: 'test.pdf', displayMode: 'paged' });

  expect(true).toBe(true);
});

it('accepts object and array as the ink point format only', () => {
  // inkPointFormat is optional (defaults to 'object')
  accept({ source: 'test.pdf', inkPointFormat: 'object' });
  accept({ source: 'test.pdf', inkPointFormat: 'array' });

  // @ts-expect-error: only 'object' and 'array' are valid ink point formats
  accept({ source: 'test.pdf', inkPointFormat: 'tuple' });

  expect(true).toBe(true);
});

// The handler receives visible-page coordinates and a zero-based page index.
it('accepts the page press callback and edge tap toggle', () => {
  accept({
    source: 'test.pdf',
    edgeTapsTurnPages: false,
    onPagePress: ({ nativeEvent: { page, point } }) => {
      expect(typeof page).toBe('number');
      expect(typeof point.x).toBe('number');
      expect(typeof point.y).toBe('number');
    },
  });
  // @ts-expect-error: the toggle is boolean
  accept({ source: 'test.pdf', edgeTapsTurnPages: 'false' });
  expect(true).toBe(true);
});

it('accepts a view ref and a serialisable position', () => {
  const ref = createRef<ExpoPdfMarkupViewRef>();
  accept({ source: 'test.pdf', ref });
  const position: ViewPosition = { page: 1, point: { x: -10, y: 120 }, zoom: 2 };
  expect(JSON.parse(JSON.stringify(position))).toEqual(position);
});

it('accepts versioned markers and marker events through the public view API', () => {
  const data: import('../index').MarkersData = {
    version: 1,
    markers: [{ id: 'target', page: 0, point: { x: 25, y: 30 }, color: '#334455', icon: 'flag' }],
  };
  const ref = createRef<ExpoPdfMarkupViewRef>();
  accept({
    source: 'test.pdf',
    ref,
    markers: JSON.stringify(data),
    onMarkerPress: ({ nativeEvent }) => expect(typeof nativeEvent.id).toBe('string'),
    onMarkerMoved: ({ nativeEvent }) => expect(typeof nativeEvent.point.x).toBe('number'),
  });
  const pulse = () => ref.current?.pulseMarker('target');
  expect(pulse()).toBeUndefined();
});
