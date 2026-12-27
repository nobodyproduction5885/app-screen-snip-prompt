import assert from "node:assert/strict";
import test from "node:test";
import { CONTEXT_MIME, imageFirstClipboardTypes } from "../src/shared/clipboard-item.ts";

test("default clipboard does not offer a competing full JSON text/plain representation", () => {
  const image = { type: "image/png" };
  const context = { type: CONTEXT_MIME };
  const entry = imageFirstClipboardTypes(image, context);
  assert.deepEqual(Object.keys(entry), ["image/png", CONTEXT_MIME]);
  assert.equal(entry["image/png"], image);
  assert.equal(entry[CONTEXT_MIME], context);
  assert.ok(!("text/plain" in entry));
});
