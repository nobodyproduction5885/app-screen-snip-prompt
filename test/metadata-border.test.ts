import assert from "node:assert/strict";
import test from "node:test";
import { PNG } from "pngjs";
import { addMetadataBorder, sourcePixelsEqual } from "../src/shared/metadata-border.ts";

function fixture(width = 180, height = 24): Buffer {
  const image = new PNG({ width, height });
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      image.data[offset] = (x * 17 + y * 3) % 256;
      image.data[offset + 1] = (x * 5 + y * 29) % 256;
      image.data[offset + 2] = (x * 11 + y * 7) % 256;
      image.data[offset + 3] = 255;
    }
  }
  return PNG.sync.write(image);
}

test("metadata border is appended outside the authoritative source rectangle", () => {
  const source = fixture();
  const result = addMetadataBorder(source, [
    "PRESET: DEVELOPMENT HANDOFF",
    "ROUTE: DEVELOPMENT",
    "BITES: CONNECTOR-FIRST | EXACT-HEAD",
  ]);
  const original = PNG.sync.read(source);
  const processed = PNG.sync.read(result.png);

  assert.equal(processed.width, original.width);
  assert.equal(processed.height, original.height + result.border.height);
  assert.deepEqual(result.sourceRect, { x: 0, y: 0, width: original.width, height: original.height });
  assert.equal(sourcePixelsEqual(source, result.png), true);
});

test("decoded original crop pixels are byte-identical after border composition", () => {
  const source = fixture(96, 17);
  const result = addMetadataBorder(source, ["PRESET: TEST", "ROUTE: DEV"], { scale: 1, padding: 4 });
  const original = PNG.sync.read(source);
  const processed = PNG.sync.read(result.png);
  const rowBytes = original.width * 4;

  for (let y = 0; y < original.height; y += 1) {
    const sourceOffset = y * rowBytes;
    const processedOffset = y * processed.width * 4;
    assert.deepEqual(
      processed.data.subarray(processedOffset, processedOffset + rowBytes),
      original.data.subarray(sourceOffset, sourceOffset + rowBytes),
      `pixel row ${y} changed`,
    );
  }
});

test("metadata composition is deterministic for identical PNG and lines", () => {
  const source = fixture(140, 20);
  const lines = ["PRESET: ROUTE", "BITES: CONNECTOR-FIRST"];
  const first = addMetadataBorder(source, lines);
  const second = addMetadataBorder(source, lines);
  assert.equal(first.png.equals(second.png), true);
});

test("rendered border contains foreground pixels and does not rely on source pixels", () => {
  const source = fixture(160, 20);
  const result = addMetadataBorder(source, ["PRESET: DEVELOPMENT"]);
  const processed = PNG.sync.read(result.png);
  let foregroundLike = 0;

  for (let y = result.sourceRect.height; y < processed.height; y += 1) {
    for (let x = 0; x < processed.width; x += 1) {
      const offset = (y * processed.width + x) * 4;
      if (
        processed.data[offset]! > 220 &&
        processed.data[offset + 1]! > 220 &&
        processed.data[offset + 2]! > 220
      ) {
        foregroundLike += 1;
      }
    }
  }

  assert.ok(foregroundLike > 0);
});

test("narrow crop keeps all source pixels and expands only empty canvas for readable footer", () => {
  const source = fixture(36, 20);
  const requestedWidth = 520;
  const rendered = addMetadataBorder(source, [
    "FEEDBACK: I DON'T LIKE THIS",
    "ORIGIN: SCREEN REGION",
    "DISPLAY: 1 | CROP: 36X20",
  ], { minWidth: requestedWidth });
  const processed = PNG.sync.read(rendered.png);
  assert.equal(processed.width, requestedWidth);
  assert.equal(rendered.border.width, requestedWidth);
  assert.deepEqual(rendered.sourceRect, { x: 0, y: 0, width: 36, height: 20 });
  assert.equal(sourcePixelsEqual(source, rendered.png), true);
  const original = PNG.sync.read(source);
  for (let y = 0; y < original.height; y += 1) {
    const target = processed.data.subarray(y * processed.width * 4, y * processed.width * 4 + 36 * 4);
    assert.deepEqual(target, original.data.subarray(y * 36 * 4, (y + 1) * 36 * 4));
  }
});
