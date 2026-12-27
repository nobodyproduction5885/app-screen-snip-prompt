import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

test("v2 schema and public synthetic example mirror the image-first producer shape", async () => {
  const schema = JSON.parse(await readFile(new URL("../schemas/routing-context-v2.schema.json", import.meta.url), "utf8"));
  const sample = JSON.parse(await readFile(new URL("../examples/routing-context-v2.synthetic.json", import.meta.url), "utf8"));
  assert.equal(schema.properties.schemaVersion.const, 2);
  assert.equal(sample.schemaVersion, 2);
  assert.deepEqual(Object.keys(sample), schema.required);
  assert.deepEqual(Object.keys(sample.preset), schema.properties.preset.required);
  assert.deepEqual(Object.keys(sample.origin), schema.properties.origin.required);
  assert.equal(sample.origin.applicationVerified, false);
  assert.equal(sample.origin.userLabel, null);
  assert.equal(sample.preset.stamp, "I DON'T LIKE THIS");
  assert.equal(sample.route, "feedback");
  assert.ok(sample.image.processed.width >= sample.image.crop.width);
  assert.equal(sample.image.processed.height, sample.image.crop.height + sample.image.metadataBorder.height);
  assert.equal(sample.image.metadataBorder.width, sample.image.processed.width);
  assert.equal(sample.prompt.catalog.revision, "0".repeat(64));
});
