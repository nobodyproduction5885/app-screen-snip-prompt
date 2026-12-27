import assert from "node:assert/strict";
import test from "node:test";
import { normalizeSelection, toPhysicalCrop } from "../src/shared/geometry.ts";

test("drag direction does not change normalized selection", () => {
  const forward = normalizeSelection({ x: 10, y: 20 }, { x: 110, y: 70 }, { width: 200, height: 100 });
  const reverse = normalizeSelection({ x: 110, y: 70 }, { x: 10, y: 20 }, { width: 200, height: 100 });
  assert.deepEqual(reverse, forward);
  assert.deepEqual(forward, { x: 10, y: 20, width: 100, height: 50 });
});

test("selection is clamped to display DIP bounds", () => {
  assert.deepEqual(
    normalizeSelection({ x: -10, y: -20 }, { x: 500, y: 300 }, { width: 200, height: 100 }),
    { x: 0, y: 0, width: 200, height: 100 },
  );
});

test("physical crop uses actual capture dimensions, not an assumed DPI scale", () => {
  const crop = toPhysicalCrop(
    { x: 25, y: 10, width: 50, height: 30 },
    { width: 100, height: 50 },
    { width: 250, height: 125 },
  );
  assert.deepEqual(crop, { x: 62, y: 25, width: 126, height: 75 });
});
