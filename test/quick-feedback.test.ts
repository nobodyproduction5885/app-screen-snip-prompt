import assert from "node:assert/strict";
import test from "node:test";
import { DEFAULT_PRESETS } from "../src/shared/default-presets.ts";
import { ProductError } from "../src/shared/errors.ts";
import { createStampLines, normalizeOriginLabel, stampMinimumWidth } from "../src/shared/quick-feedback.ts";

test("feedback stamp prints selected short phrase, truthful origin and OS display id", () => {
  const first = DEFAULT_PRESETS[0]!;
  const lines = createStampLines(first, "", "7", { width: 1521, height: 956 });
  assert.deepEqual(lines, [
    "FEEDBACK: I DON'T LIKE THIS",
    "ORIGIN: SCREEN REGION",
    "DISPLAY: 7 | CROP: 1521X956",
  ]);
  assert.ok(stampMinimumWidth(lines) > 100);
  assert.deepEqual(createStampLines(first, "  App Screen Snip  ", "7", { width: 1, height: 1 })[1],
    "ORIGIN USER: App Screen Snip");
});

test("manual origin label is bounded, printable and not app-authenticated", () => {
  assert.equal(normalizeOriginLabel("  My App  "), "My App");
  for (const bad of [null, "bad\nurl", "a".repeat(49), "https://host?token=x", "emoji🙂"]) {
    assert.throws(() => normalizeOriginLabel(bad), (error: unknown) =>
      error instanceof ProductError && error.code === "ORIGIN_LABEL");
  }
});

test("unobserved display or empty physical region is not stamped as verified origin", () => {
  assert.throws(() => createStampLines(DEFAULT_PRESETS[0]!, "", "unknown-window", { width: 3, height: 3 }),
    /captured display/);
  assert.throws(() => createStampLines(DEFAULT_PRESETS[0]!, "", "2", { width: 0, height: 3 }),
    /nonempty pixel crop/);
});
