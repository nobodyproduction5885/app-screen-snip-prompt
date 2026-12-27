import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import { ProductError } from "../src/shared/errors.ts";
import { DEFAULT_PRESETS } from "../src/shared/default-presets.ts";
import { normalizePresets, parsePresetsJson, presetBySlot } from "../src/shared/presets.ts";

const valid = [
  {
    id: "development",
    slot: 2,
    label: "Development",
    stamp: "FIX THIS",
    promptTokens: ["~cf", "~eh"],
    route: "development",
    includeMetadataBorder: false,
  },
  {
    id: "general",
    slot: 1,
    label: "General",
    stamp: "CHECK THIS",
    promptTokens: ["~rp"],
    route: "general",
    includeMetadataBorder: true,
  },
];

test("presets normalize into numeric slot order", () => {
  const result = normalizePresets(valid);
  assert.deepEqual(result.map((preset) => preset.slot), [1, 2]);
});

test("duplicate slots fail closed", () => {
  const value = structuredClone(valid);
  value[1]!.slot = 2;
  assert.throws(() => normalizePresets(value), (error: unknown) =>
    error instanceof ProductError && error.code === "PRESET_SCHEMA");
});

test("unknown preset slot fails explicitly", () => {
  const presets = normalizePresets(valid);
  assert.throws(() => presetBySlot(presets, 9), (error: unknown) =>
    error instanceof ProductError && error.code === "UNKNOWN_PRESET");
});


test("compiled defaults match the source JSON contract", async () => {
  const source = await readFile(new URL("../presets/default.json", import.meta.url), "utf8");
  const fromJson = parsePresetsJson(source);
  const compiled = normalizePresets(DEFAULT_PRESETS);

  assert.deepEqual(compiled, fromJson);
});

test("nine compiled feedback slots have unique short stamps and preserve upstream tokens", () => {
  const presets = normalizePresets(DEFAULT_PRESETS);
  assert.deepEqual(presets.map((preset) => preset.slot), [1, 2, 3, 4, 5, 6, 7, 8, 9]);
  assert.equal(presets[0]?.stamp, "I DON'T LIKE THIS");
  assert.ok(presets.every((preset) => preset.includeMetadataBorder));
  assert.equal(new Set(presets.map((preset) => preset.stamp)).size, 9);
  assert.ok(presets.every((preset) => preset.promptTokens.length > 0));
});

test("unsupported stamp glyphs and long feedback refuse invalid presets", () => {
  const value = structuredClone(valid);
  value[0]!.stamp = "Contains 😀";
  assert.throws(() => normalizePresets(value), (error: unknown) =>
    error instanceof ProductError && error.code === "PRESET_SCHEMA");
});
