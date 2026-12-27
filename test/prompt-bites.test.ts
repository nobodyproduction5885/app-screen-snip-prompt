import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createRequire } from "node:module";
import test from "node:test";
import { expandPromptBites } from "../src/shared/prompt-bites.ts";

const require = createRequire(import.meta.url);
const catalogPath = require.resolve("@nobodyworld/agent-prompt-bites/catalogs/default.json");
const catalogText = await readFile(catalogPath, "utf8");

test("qualified prompt-bites artifact resolves configured tokens deterministically", () => {
  const first = expandPromptBites(catalogText, ["~cf", "~eh"]);
  const second = expandPromptBites(catalogText, ["~cf", "~eh"]);
  assert.deepEqual(first, second);
  assert.equal(first.inputs.length, 2);
  assert.deepEqual(first.contributors.map((item) => item.id), ["connector-first", "exact-head"]);
  assert.match(first.catalog.revision, /^[0-9a-f]{64}$/);
});

test("unknown prompt-bite token fails through the upstream engine", () => {
  assert.throws(() => expandPromptBites(catalogText, ["missing-token"]), /Unknown prompt-bite token/);
});
