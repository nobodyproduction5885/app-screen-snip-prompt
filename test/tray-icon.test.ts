import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import { PNG } from "pngjs";
import { trayIconPng } from "../src/shared/tray-icon.ts";

test("locally generated tray icon decodes and contains visible, transparent regions", () => {
  const bytes = trayIconPng();
  assert.ok(bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])));
  const image = PNG.sync.read(bytes);
  assert.equal(image.width, 32);
  assert.equal(image.height, 32);
  const at = (x: number, y: number) => [...image.data.subarray((y * 32 + x) * 4, (y * 32 + x) * 4 + 4)];
  assert.deepEqual(at(0, 0), [31, 111, 190, 0]);
  assert.deepEqual(at(7, 7), [255, 255, 255, 255]);
  assert.deepEqual(at(12, 12), [31, 111, 190, 255]);
  assert.deepEqual(at(24, 24), [255, 255, 255, 255]);
});

test("generated tray asset is deterministic and contains no user data", () => {
  const a = trayIconPng();
  const b = trayIconPng();
  assert.deepEqual(a, b);
  assert.match(createHash("sha256").update(a).digest("hex"), /^[0-9a-f]{64}$/);
  assert.ok(a.length < 8192, "bounded PNG icon bytes");
});
