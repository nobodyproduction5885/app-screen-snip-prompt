import { PNG } from "pngjs";
import { ProductError } from "./errors.ts";

export interface MetadataBorderOptions {
  scale?: number;
  padding?: number;
  lineGap?: number;
  minWidth?: number;
  background?: readonly [number, number, number, number];
  foreground?: readonly [number, number, number, number];
}

export interface MetadataBorderResult {
  png: Buffer;
  sourceRect: { x: 0; y: 0; width: number; height: number };
  border: { present: true; width: number; height: number };
}

const FONT: Record<string, readonly string[]> = {
  " ": ["00000","00000","00000","00000","00000","00000","00000"],
  A: ["01110","10001","10001","11111","10001","10001","10001"],
  B: ["11110","10001","10001","11110","10001","10001","11110"],
  C: ["01111","10000","10000","10000","10000","10000","01111"],
  D: ["11110","10001","10001","10001","10001","10001","11110"],
  E: ["11111","10000","10000","11110","10000","10000","11111"],
  F: ["11111","10000","10000","11110","10000","10000","10000"],
  G: ["01111","10000","10000","10111","10001","10001","01111"],
  H: ["10001","10001","10001","11111","10001","10001","10001"],
  I: ["11111","00100","00100","00100","00100","00100","11111"],
  J: ["00111","00010","00010","00010","10010","10010","01100"],
  K: ["10001","10010","10100","11000","10100","10010","10001"],
  L: ["10000","10000","10000","10000","10000","10000","11111"],
  M: ["10001","11011","10101","10101","10001","10001","10001"],
  N: ["10001","11001","10101","10011","10001","10001","10001"],
  O: ["01110","10001","10001","10001","10001","10001","01110"],
  P: ["11110","10001","10001","11110","10000","10000","10000"],
  Q: ["01110","10001","10001","10001","10101","10010","01101"],
  R: ["11110","10001","10001","11110","10100","10010","10001"],
  S: ["01111","10000","10000","01110","00001","00001","11110"],
  T: ["11111","00100","00100","00100","00100","00100","00100"],
  U: ["10001","10001","10001","10001","10001","10001","01110"],
  V: ["10001","10001","10001","10001","10001","01010","00100"],
  W: ["10001","10001","10001","10101","10101","10101","01010"],
  X: ["10001","10001","01010","00100","01010","10001","10001"],
  Y: ["10001","10001","01010","00100","00100","00100","00100"],
  Z: ["11111","00001","00010","00100","01000","10000","11111"],
  "0": ["01110","10001","10011","10101","11001","10001","01110"],
  "1": ["00100","01100","00100","00100","00100","00100","01110"],
  "2": ["01110","10001","00001","00010","00100","01000","11111"],
  "3": ["11110","00001","00001","01110","00001","00001","11110"],
  "4": ["00010","00110","01010","10010","11111","00010","00010"],
  "5": ["11111","10000","10000","11110","00001","00001","11110"],
  "6": ["01110","10000","10000","11110","10001","10001","01110"],
  "7": ["11111","00001","00010","00100","01000","01000","01000"],
  "8": ["01110","10001","10001","01110","10001","10001","01110"],
  "9": ["01110","10001","10001","01111","00001","00001","01110"],
  "'": ["00100","00100","00100","00000","00000","00000","00000"],
  "!": ["00100","00100","00100","00100","00100","00000","00100"],
  "-": ["00000","00000","00000","11111","00000","00000","00000"],
  "_": ["00000","00000","00000","00000","00000","00000","11111"],
  ":": ["00000","00100","00100","00000","00100","00100","00000"],
  "/": ["00001","00010","00010","00100","01000","01000","10000"],
  ".": ["00000","00000","00000","00000","00000","00100","00100"],
  "|": ["00100","00100","00100","00100","00100","00100","00100"],
  "~": ["00000","00000","01001","10110","00000","00000","00000"],
  "?": ["01110","10001","00001","00010","00100","00000","00100"],
};

function boundedInt(value: number | undefined, fallback: number, min: number, max: number, name: string): number {
  const resolved = value ?? fallback;
  if (!Number.isInteger(resolved) || resolved < min || resolved > max) {
    throw new ProductError("METADATA_BORDER_OPTIONS", `${name} must be an integer from ${min} through ${max}.`);
  }
  return resolved;
}

function setPixel(image: PNG, x: number, y: number, color: readonly [number, number, number, number]): void {
  if (x < 0 || y < 0 || x >= image.width || y >= image.height) return;
  const offset = (y * image.width + x) * 4;
  image.data[offset] = color[0];
  image.data[offset + 1] = color[1];
  image.data[offset + 2] = color[2];
  image.data[offset + 3] = color[3];
}

function glyphFor(character: string): readonly string[] {
  return FONT[character] ?? FONT["?"]!;
}

function fitLine(text: string, width: number, scale: number, padding: number): string {
  const glyphAdvance = 6 * scale;
  const available = Math.max(0, width - padding * 2);
  const maxCharacters = Math.floor((available + scale) / glyphAdvance);
  if (maxCharacters <= 0) return "";
  const normalized = text.toUpperCase().replace(/[^ -~]/g, "?");
  if (normalized.length <= maxCharacters) return normalized;
  if (maxCharacters <= 3) return ".".repeat(maxCharacters);
  return `${normalized.slice(0, maxCharacters - 3)}...`;
}

function drawText(
  image: PNG,
  text: string,
  x: number,
  y: number,
  scale: number,
  foreground: readonly [number, number, number, number],
): void {
  let cursor = x;
  for (const character of text) {
    const glyph = glyphFor(character);
    glyph.forEach((row, rowIndex) => {
      [...row].forEach((bit, columnIndex) => {
        if (bit !== "1") return;
        for (let dy = 0; dy < scale; dy += 1) {
          for (let dx = 0; dx < scale; dx += 1) {
            setPixel(
              image,
              cursor + columnIndex * scale + dx,
              y + rowIndex * scale + dy,
              foreground,
            );
          }
        }
      });
    });
    cursor += 6 * scale;
  }
}

export function addMetadataBorder(
  sourcePng: Buffer,
  lines: readonly string[],
  options: MetadataBorderOptions = {},
): MetadataBorderResult {
  if (!Buffer.isBuffer(sourcePng) || sourcePng.byteLength === 0) {
    throw new ProductError("METADATA_BORDER_INPUT", "Source PNG must be a nonempty buffer.");
  }
  if (lines.length === 0 || lines.length > 4) {
    throw new ProductError("METADATA_BORDER_INPUT", "Metadata border requires 1-4 text lines.");
  }

  let source: PNG;
  try {
    source = PNG.sync.read(sourcePng);
  } catch (error) {
    throw new ProductError("METADATA_BORDER_INPUT", `Source image is not a valid PNG: ${(error as Error).message}`);
  }

  const scale = boundedInt(options.scale, 2, 1, 4, "scale");
  const padding = boundedInt(options.padding, 8, 2, 32, "padding");
  const lineGap = boundedInt(options.lineGap, 4, 0, 16, "lineGap");
  const lineHeight = 7 * scale;
  const borderHeight = padding * 2 + lineHeight * lines.length + lineGap * (lines.length - 1);
  // Short source crops still need a complete legible stamp; extend only the
  // canvas outside the original source region, never scale/overpaint its pixels.
  const minWidth = boundedInt(options.minWidth, source.width, 1, 8192, "minWidth");
  const output = new PNG({ width: Math.max(source.width, minWidth), height: source.height + borderHeight });
  const background = options.background ?? [20, 22, 26, 255] as const;
  const foreground = options.foreground ?? [245, 247, 250, 255] as const;

  for (let y = 0; y < output.height; y += 1) {
    for (let x = 0; x < output.width; x += 1) {
      setPixel(output, x, y, background);
    }
  }

  const sourceRowBytes = source.width * 4;
  for (let y = 0; y < source.height; y += 1) {
    const sourceOffset = y * sourceRowBytes;
    const targetOffset = y * output.width * 4;
    source.data.copy(output.data, targetOffset, sourceOffset, sourceOffset + sourceRowBytes);
  }

  lines.forEach((line, index) => {
    const fitted = fitLine(line, output.width, scale, padding);
    drawText(
      output,
      fitted,
      padding,
      source.height + padding + index * (lineHeight + lineGap),
      scale,
      foreground,
    );
  });

  return {
    png: PNG.sync.write(output),
    sourceRect: { x: 0, y: 0, width: source.width, height: source.height },
    border: { present: true, width: output.width, height: borderHeight },
  };
}

export function sourcePixelsEqual(sourcePng: Buffer, processedPng: Buffer): boolean {
  const source = PNG.sync.read(sourcePng);
  const processed = PNG.sync.read(processedPng);
  if (processed.width < source.width || processed.height < source.height) return false;
  const rowBytes = source.width * 4;
  for (let y = 0; y < source.height; y += 1) {
    const sourceOffset = y * rowBytes;
    const processedOffset = y * processed.width * 4;
    if (!source.data.subarray(sourceOffset, sourceOffset + rowBytes)
      .equals(processed.data.subarray(processedOffset, processedOffset + rowBytes))) {
      return false;
    }
  }
  return true;
}
