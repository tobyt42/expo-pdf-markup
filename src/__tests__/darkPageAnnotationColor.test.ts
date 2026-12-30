import colours from '../../fixtures/dark-page-colours.json';
import { darkPageAnnotationColor } from '../darkPageAnnotationColor';

describe('dark-page annotation colours', () => {
  it.each(colours)('converts $input to $expected', ({ input, expected }) => {
    expect(darkPageAnnotationColor(input)).toBe(expected);
  });
});
