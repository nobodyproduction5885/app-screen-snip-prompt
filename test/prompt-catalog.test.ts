import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { createRequire } from "node:module";
import test from "node:test";
import { parseCatalogJson } from "@nobodyworld/agent-prompt-bites/dist/index.js";
import {
  EMBEDDED_PROMPT_CATALOG_BYTES,
  EMBEDDED_PROMPT_CATALOG_REVISION,
  EMBEDDED_PROMPT_CATALOG_SHA256,
  EMBEDDED_PROMPT_CATALOG_TEXT,
} from "../src/generated/prompt-catalog.ts";
import { expandPromptBites } from "../src/shared/prompt-bites.ts";

const require = createRequire(import.meta.url);
const qualifiedCatalogPath = require.resolve(
  "@nobodyworld/agent-prompt-bites/catalogs/default.json",
);

test("compiled catalog bytes equal the exact installed qualified catalog", async () => {
  const qualifiedText = await readFile(qualifiedCatalogPath, "utf8");
  assert.equal(EMBEDDED_PROMPT_CATALOG_TEXT, qualifiedText);
  assert.equal(
    EMBEDDED_PROMPT_CATALOG_BYTES,
    Buffer.byteLength(qualifiedText, "utf8"),
  );
  assert.equal(
    EMBEDDED_PROMPT_CATALOG_SHA256,
    createHash("sha256").update(qualifiedText, "utf8").digest("hex"),
  );

  const parsed = parseCatalogJson(EMBEDDED_PROMPT_CATALOG_TEXT);
  assert.equal(parsed.revision, EMBEDDED_PROMPT_CATALOG_REVISION);
  assert.ok(parsed.entries.length > 0);
});

test("compiled catalog preserves upstream deterministic expansion and failures", () => {
  const first = expandPromptBites(EMBEDDED_PROMPT_CATALOG_TEXT, ["~cf", "~eh"]);
  const second = expandPromptBites(EMBEDDED_PROMPT_CATALOG_TEXT, ["~cf", "~eh"]);
  assert.deepEqual(first, second);
  assert.equal(first.catalog.revision, EMBEDDED_PROMPT_CATALOG_REVISION);
  assert.deepEqual(
    first.contributors.map((contributor) => contributor.id),
    ["connector-first", "exact-head"],
  );
  assert.throws(
    () => expandPromptBites(EMBEDDED_PROMPT_CATALOG_TEXT, ["missing-token"]),
    /Unknown prompt-bite token/,
  );
});
