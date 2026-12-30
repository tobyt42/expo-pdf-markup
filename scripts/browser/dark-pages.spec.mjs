import { test, expect } from '@playwright/test';

// Read composited screen pixels, so the page's CSS filter and separate layers
// are included. Reading the PDF or annotation canvas backing store would miss them.
async function pixels(page, points) {
  const screenshot = await page.screenshot({ scale: 'css' });
  return page.evaluate(
    async ({ image, points }) => {
      const img = new Image();
      img.src = `data:image/png;base64,${image}`;
      await img.decode();
      const canvas = document.createElement('canvas');
      canvas.width = img.width;
      canvas.height = img.height;
      const ctx = canvas.getContext('2d');
      ctx.drawImage(img, 0, 0);
      return points.map(({ x, y }) =>
        Array.from(ctx.getImageData(Math.round(x), Math.round(y), 1, 1).data.slice(0, 3))
      );
    },
    { image: screenshot.toString('base64'), points }
  );
}

function near(actual, expected, tolerance = 2) {
  for (let channel = 0; channel < 3; channel++) {
    expect(
      Math.abs(actual[channel] - expected[channel]),
      `pixel ${actual}, expected ${expected}`
    ).toBeLessThanOrEqual(tolerance);
  }
}

function luminance(rgb) {
  const channels = rgb
    .map((v) => v / 255)
    .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
  return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
}

function contrast(a, b) {
  const [lighter, darker] = [luminance(a), luminance(b)].sort((a, b) => b - a);
  return (lighter + 0.05) / (darker + 0.05);
}

async function ready(page, index) {
  const pdf = page.locator(`[data-pdf-page="${index}"] [data-pdf-layer="pdf"]`);
  await expect(pdf).toHaveAttribute('data-pdf-render-state', 'complete');
  return pdf;
}

async function pagePoint(page, index, width, height) {
  const bounds = await (await ready(page, index)).boundingBox();
  return (x, y) => ({
    x: bounds.x + (x / width) * bounds.width,
    y: bounds.y + (y / height) * bounds.height,
  });
}

async function toggleBook(page) {
  await page.getByText('Book mode', { exact: true }).locator('..').getByRole('switch').click();
}

async function turn(page, nextPage) {
  await page.keyboard.press('ArrowRight');
  await expect(page.getByTestId('page-readout')).toContainText(`Page ${nextPage} of 3`);
  await ready(page, nextPage - 1);
  // Wait for the book strip to settle before sampling the rendered pixels.
  await expect
    .poll(async () => {
      const slot = page.locator(`[data-book-slot="${nextPage - 1}"]`);
      const box = await slot.boundingBox();
      return Math.round(box.x);
    })
    .toBe(0);
}

const paper = [24, 24, 24];
const content = [231, 231, 231];

test('dark pages render actual paper, ink, annotations, markers, and highlights', async ({
  page,
}) => {
  await page.goto('./');
  await page.getByText('Dark pages regression', { exact: true }).click();
  await expect(page.getByTestId('page-readout')).toContainText('Page 1 of 3');
  await toggleBook(page);
  await ready(page, 0);
  const point = await pagePoint(page, 0, 600, 840);
  const samples = [point(30, 30), point(120, 120), point(300, 120)];
  const light = await pixels(page, samples);
  near(light[0], [255, 255, 255]);
  near(light[1], [0, 0, 0]);
  near(light[2], [0, 0, 0]); // embedded black PDF ink

  await page.getByRole('switch', { name: 'Dark pages' }).click();
  const dark = await pixels(page, samples);
  near(dark[0], paper);
  near(dark[1], content);
  near(dark[2], content);

  const forward = page.getByRole('button', { name: 'Go to target marker' });
  const filled = forward.locator('[data-pdf-marker-circle]');
  const filledBounds = await filled.boundingBox();
  // Sample the upper-left interior, safely away from the arrow's antialiased
  // strokes at the small fit-to-page scale on both macOS and Linux.
  const filledPixel = await pixels(page, [
    { x: filledBounds.x + filledBounds.width * 0.3, y: filledBounds.y + filledBounds.height * 0.3 },
  ]);
  near(filledPixel[0], [139, 184, 231]);
  await expect(filled).toHaveCSS('color', 'rgb(0, 0, 0)');

  // Draw a default-alpha highlight over the black interior and adjacent paper.
  await page.getByText('Highlight', { exact: true }).click();
  await page.getByText('Yellow', { exact: true }).click();
  const start = point(60, 60),
    end = point(200, 200);
  await page.mouse.move(start.x, start.y);
  await page.mouse.down();
  await page.mouse.move(end.x, end.y, { steps: 6 });
  await page.mouse.up();
  const highlightSamples = [point(70, 70), point(120, 120), point(30, 30)];
  const highlight = await pixels(page, highlightSamples);
  expect(contrast(highlight[0], highlight[1])).toBeGreaterThanOrEqual(3);
  near(highlight[0], [140, 140, 52]);
  near(highlight[2], paper);

  await page.getByText('Show read-only sample', { exact: true }).click();
  const strokes = [point(130, 300), point(290, 300), point(450, 300)];
  const withReadOnly = await pixels(page, [...highlightSamples, ...strokes]);
  expect(withReadOnly.slice(0, 3)).toEqual(highlight);
  near(withReadOnly[3], [237, 237, 237]);
  near(withReadOnly[4], [213, 166, 240]);
  near(withReadOnly[5], [169, 205, 239]);
  await page.getByText('Swap layers', { exact: true }).click();
  await expect.poll(() => pixels(page, strokes)).toEqual(withReadOnly.slice(3));

  await page.getByText('View', { exact: true }).click();
  await turn(page, 2);
  const rotated = await pagePoint(page, 1, 840, 600);
  // Rotating the 600×840 crop clockwise moves the black rectangle to (590..740, 80..230).
  const rotatedPixels = await pixels(page, [rotated(30, 30), rotated(660, 150)]);
  near(rotatedPixels[0], paper);
  near(rotatedPixels[1], content);

  const marker = page.getByRole('button', { name: 'Go to start marker' });
  await expect(marker).toBeVisible();
  const circle = await marker.locator('[data-pdf-marker-circle]').boundingBox();
  const label = await marker.getByText('Go to start', { exact: true }).boundingBox();
  const markerPixels = await pixels(page, [
    // The back arrow is mirrored; sample the upper-right interior away from its strokes.
    { x: circle.x + circle.width * 0.7, y: circle.y + circle.height * 0.3 },
    { x: label.x + label.width / 2, y: label.y + 1 },
    { x: circle.x + circle.width / 2, y: circle.y + circle.width / 28 },
  ]);
  near(markerPixels[0], paper);
  near(markerPixels[1], paper);
  near(markerPixels[2], [139, 184, 231], 8);
  await expect(marker.getByText('Go to start', { exact: true })).toHaveCSS(
    'background-color',
    'rgb(24, 24, 24)'
  );
  // The border and glyph share the lightened marker colour.
  await expect(marker.locator('[data-pdf-marker-circle]')).toHaveCSS('color', 'rgb(139, 184, 231)');

  await turn(page, 3);
  const image = await pagePoint(page, 2, 600, 840);
  const imageSamples = await pixels(page, [image(30, 30), image(120, 120)]);
  near(imageSamples[0], paper);
  near(imageSamples[1], content);

  // Zoom around the centre and make sure the visible content still has the same shades.
  const focus = image(120, 120);
  const originalWidth = (await (await ready(page, 2)).boundingBox()).width;
  await page.mouse.move(focus.x, focus.y);
  await page.keyboard.down('Control');
  await page.mouse.wheel(0, -180);
  await page.keyboard.up('Control');
  await expect
    .poll(async () => (await (await ready(page, 2)).boundingBox()).width)
    .toBeGreaterThan(originalWidth);
  const zoomed = await pagePoint(page, 2, 600, 840);
  const zoomedSamples = await pixels(page, [zoomed(30, 30), zoomed(120, 120)]);
  near(zoomedSamples[0], paper);
  near(zoomedSamples[1], content);
});
