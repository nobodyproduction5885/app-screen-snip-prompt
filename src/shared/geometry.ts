import { ProductError } from "./errors.ts";
import type { CaptureRegion, PhysicalCrop, Point, Size } from "./contracts.ts";

function finite(value: number, name: string): number {
  if (!Number.isFinite(value)) throw new ProductError("INVALID_GEOMETRY", `${name} must be finite.`);
  return value;
}

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value));
}

export function normalizeSelection(start: Point, end: Point, dipSize: Size): CaptureRegion {
  const maxX = finite(dipSize.width, "dipSize.width");
  const maxY = finite(dipSize.height, "dipSize.height");
  if (maxX <= 0 || maxY <= 0) throw new ProductError("INVALID_DISPLAY", "Display size must be positive.");

  const startX = clamp(finite(start.x, "start.x"), 0, maxX);
  const startY = clamp(finite(start.y, "start.y"), 0, maxY);
  const endX = clamp(finite(end.x, "end.x"), 0, maxX);
  const endY = clamp(finite(end.y, "end.y"), 0, maxY);

  const left = Math.min(startX, endX);
  const top = Math.min(startY, endY);
  const right = Math.max(startX, endX);
  const bottom = Math.max(startY, endY);

  const width = right - left;
  const height = bottom - top;
  if (width < 1 || height < 1) {
    throw new ProductError("EMPTY_SELECTION", "Capture selection must be at least one DIP in each dimension.");
  }

  return { x: left, y: top, width, height };
}

export function toPhysicalCrop(region: CaptureRegion, dipSize: Size, pixelSize: Size): PhysicalCrop {
  if (dipSize.width <= 0 || dipSize.height <= 0 || pixelSize.width <= 0 || pixelSize.height <= 0) {
    throw new ProductError("INVALID_DISPLAY", "Display and capture sizes must be positive.");
  }

  const scaleX = pixelSize.width / dipSize.width;
  const scaleY = pixelSize.height / dipSize.height;

  const left = clamp(Math.floor(region.x * scaleX), 0, pixelSize.width - 1);
  const top = clamp(Math.floor(region.y * scaleY), 0, pixelSize.height - 1);
  const right = clamp(Math.ceil((region.x + region.width) * scaleX), left + 1, pixelSize.width);
  const bottom = clamp(Math.ceil((region.y + region.height) * scaleY), top + 1, pixelSize.height);

  return {
    x: left,
    y: top,
    width: right - left,
    height: bottom - top,
  };
}
