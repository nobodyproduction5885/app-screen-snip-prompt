import { ProductError } from "./errors.ts";
import type { CapturePreset, Size } from "./contracts.ts";

// Origin is user-provided, never a verified application/title/URL. Keep in RAM only.
export const MAX_ORIGIN_LABEL_LENGTH = 48;
const originCharacters = /^[a-zA-Z0-9 .:_\/'!?-]*$/;

export function normalizeOriginLabel(value: unknown): string {
  if (typeof value !== "string") {
    throw new ProductError("ORIGIN_LABEL", "Origin label must be text.");
  }
  const label = value.trim().replace(/ {2,}/g, " ");
  if (label.length > MAX_ORIGIN_LABEL_LENGTH || !originCharacters.test(label)) {
    throw new ProductError("ORIGIN_LABEL", "Origin label must be at most 48 supported printable characters.");
  }
  return label;
}

export function createStampLines(
  preset: CapturePreset,
  originLabel: string,
  displayId: string,
  crop: Size,
): string[] {
  const label = normalizeOriginLabel(originLabel);
  if (!/^-?\d{1,20}$/.test(displayId) || !Number.isInteger(crop.width) ||
      !Number.isInteger(crop.height) || crop.width < 1 || crop.height < 1) {
    throw new ProductError("STAMP_ORIGIN", "Stamp requires a captured display and nonempty pixel crop.");
  }
  return [
    `FEEDBACK: ${preset.stamp}`,
    label ? `ORIGIN USER: ${label}` : "ORIGIN: SCREEN REGION",
    `DISPLAY: ${displayId} | CROP: ${crop.width}X${crop.height}`,
  ];
}

export function stampMinimumWidth(lines: readonly string[], scale = 2, padding = 8): number {
  if (!Number.isInteger(scale) || scale < 1 || scale > 4 ||
      !Number.isInteger(padding) || padding < 2 || padding > 32 ||
      lines.length < 1 || lines.length > 4) {
    throw new ProductError("STAMP_LAYOUT", "Unsupported feedback stamp layout.");
  }
  const longest = Math.max(...lines.map((line) => line.length));
  const width = longest * 6 * scale + padding * 2;
  if (width > 8192) throw new ProductError("STAMP_LAYOUT", "Feedback stamp is too wide.");
  return width;
}
