/**
 * Minimal PNG decoder + WCAG contrast helpers (no external dependencies).
 *
 * WHY: CanvasKit paints text into a WebGL <canvas>; there is no DOM `color`
 * to read with getComputedStyle. The only ground truth for contrast is the
 * rendered pixels, so we decode Playwright screenshots and measure WCAG
 * contrast ratios directly.
 */
import zlib from 'node:zlib';
import type { Locator, Page } from '@playwright/test';

export interface RgbImage {
  width: number;
  height: number;
  /** RGB triplets, row-major. */
  data: Uint8Array;
}

export function decodePng(buf: Buffer): RgbImage {
  let pos = 8; // skip signature
  let width = 0;
  let height = 0;
  let colorType = 0;
  const idat: Buffer[] = [];
  while (pos < buf.length) {
    const len = buf.readUInt32BE(pos);
    const type = buf.toString('ascii', pos + 4, pos + 8);
    const chunk = buf.subarray(pos + 8, pos + 8 + len);
    if (type === 'IHDR') {
      width = chunk.readUInt32BE(0);
      height = chunk.readUInt32BE(4);
      const bitDepth = chunk[8];
      colorType = chunk[9];
      if (bitDepth !== 8 || chunk[12] !== 0 || (colorType !== 2 && colorType !== 6)) {
        throw new Error(`Unsupported PNG (depth=${bitDepth}, type=${colorType})`);
      }
    } else if (type === 'IDAT') {
      idat.push(chunk);
    } else if (type === 'IEND') {
      break;
    }
    pos += 12 + len;
  }
  const bpp = colorType === 6 ? 4 : 3;
  const raw = zlib.inflateSync(Buffer.concat(idat));
  const stride = width * bpp;
  const out = new Uint8Array(width * height * 3);
  const prev = new Uint8Array(stride);
  const cur = new Uint8Array(stride);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (stride + 1)];
    const line = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1));
    for (let x = 0; x < stride; x++) {
      const a = x >= bpp ? cur[x - bpp] : 0;
      const b = prev[x];
      const c = x >= bpp ? prev[x - bpp] : 0;
      let v = line[x];
      if (filter === 1) v += a;
      else if (filter === 2) v += b;
      else if (filter === 3) v += (a + b) >> 1;
      else if (filter === 4) {
        const p = a + b - c;
        const pa = Math.abs(p - a);
        const pb = Math.abs(p - b);
        const pc = Math.abs(p - c);
        v += pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      }
      cur[x] = v & 0xff;
    }
    for (let x = 0; x < width; x++) {
      out.set(cur.subarray(x * bpp, x * bpp + 3), (y * width + x) * 3);
    }
    prev.set(cur);
  }
  return { width, height, data: out };
}

/** WCAG 2.x relative luminance of an sRGB colour (0..1). */
export function luminance(r: number, g: number, b: number): number {
  const lin = (c: number) => {
    const s = c / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
}

export function contrastRatio(l1: number, l2: number): number {
  const [hi, lo] = l1 > l2 ? [l1, l2] : [l2, l1];
  return (hi + 0.05) / (lo + 0.05);
}

/** Mean luminance of the whole viewport – a cheap "is the theme dark?" probe. */
export async function meanLuminance(page: Page): Promise<number> {
  const img = decodePng(await page.screenshot());
  let sum = 0;
  const n = img.width * img.height;
  for (let i = 0; i < n; i++) {
    sum += luminance(img.data[i * 3], img.data[i * 3 + 1], img.data[i * 3 + 2]);
  }
  return sum / n;
}

/**
 * Estimates the text/background contrast inside a semantics node's box:
 *   background = most frequent colour (quantised) in the box,
 *   foreground = the pixel with the greatest contrast against it
 *                (glyph stems are solid; anti-aliased edges sit in between).
 */
export async function measureTextContrast(locator: Locator): Promise<number> {
  const png = await locator.screenshot();
  const img = decodePng(png);
  const counts = new Map<number, number>();
  const n = img.width * img.height;
  for (let i = 0; i < n; i++) {
    const key =
      ((img.data[i * 3] >> 3) << 10) | ((img.data[i * 3 + 1] >> 3) << 5) | (img.data[i * 3 + 2] >> 3);
    counts.set(key, (counts.get(key) ?? 0) + 1);
  }
  const [bgKey] = [...counts.entries()].sort((a, b) => b[1] - a[1])[0];
  const bgL = luminance(((bgKey >> 10) & 31) << 3, ((bgKey >> 5) & 31) << 3, (bgKey & 31) << 3);
  let best = 1;
  for (let i = 0; i < n; i++) {
    const l = luminance(img.data[i * 3], img.data[i * 3 + 1], img.data[i * 3 + 2]);
    best = Math.max(best, contrastRatio(l, bgL));
  }
  return best;
}
