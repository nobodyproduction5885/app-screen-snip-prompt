import { ProductError } from "./errors.ts";
import type { CapturePreset } from "./contracts.ts";

const idPattern = /^[a-z0-9][a-z0-9-]{0,63}$/;
const routePattern = /^[a-z0-9][a-z0-9._:/-]{0,95}$/;
const tokenPattern = /^[a-z0-9~][a-z0-9._:~-]{0,63}$/;

function record(value: unknown, context: string): Record<string, unknown> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    throw new ProductError("PRESET_SCHEMA", `${context} must be an object.`);
  }
  return value as Record<string, unknown>;
}

function exactKeys(value: Record<string, unknown>, allowed: string[], context: string): void {
  const set = new Set(allowed);
  const unknown = Object.keys(value).filter((key) => !set.has(key));
  if (unknown.length) throw new ProductError("PRESET_SCHEMA", `${context} has unknown fields.`, { fields: unknown.sort() });
}

function boundedString(value: unknown, name: string, max: number, pattern?: RegExp): string {
  if (typeof value !== "string" || value.length === 0 || value.length > max) {
    throw new ProductError("PRESET_SCHEMA", `${name} must be a nonempty string of at most ${max} characters.`);
  }
  if (pattern && !pattern.test(value)) throw new ProductError("PRESET_SCHEMA", `${name} has invalid format.`, { value });
  return value;
}

export function normalizePresets(value: unknown): CapturePreset[] {
  if (!Array.isArray(value) || value.length === 0 || value.length > 9) {
    throw new ProductError("PRESET_SCHEMA", "Preset configuration must contain 1-9 entries.");
  }

  const slots = new Set<number>();
  const ids = new Set<string>();
  const result = value.map((item, index) => {
    const input = record(item, `presets[${index}]`);
    exactKeys(input, ["id", "slot", "label", "stamp", "promptTokens", "route", "includeMetadataBorder"], `presets[${index}]`);

    const id = boundedString(input.id, `presets[${index}].id`, 64, idPattern);
    if (ids.has(id)) throw new ProductError("PRESET_SCHEMA", `Duplicate preset id: ${id}.`);
    ids.add(id);

    if (!Number.isInteger(input.slot) || (input.slot as number) < 1 || (input.slot as number) > 9) {
      throw new ProductError("PRESET_SCHEMA", `presets[${index}].slot must be an integer from 1 through 9.`);
    }
    const slot = input.slot as number;
    if (slots.has(slot)) throw new ProductError("PRESET_SCHEMA", `Duplicate preset slot: ${slot}.`);
    slots.add(slot);

    const label = boundedString(input.label, `presets[${index}].label`, 80);
    const stamp = boundedString(input.stamp, `presets[${index}].stamp`, 48, /^[A-Z0-9 .:_\/'!?-]+$/);
    const route = boundedString(input.route, `presets[${index}].route`, 96, routePattern);

    if (!Array.isArray(input.promptTokens) || input.promptTokens.length === 0 || input.promptTokens.length > 16) {
      throw new ProductError("PRESET_SCHEMA", `presets[${index}].promptTokens must contain 1-16 tokens.`);
    }
    const promptTokens = input.promptTokens.map((token, tokenIndex) =>
      boundedString(token, `presets[${index}].promptTokens[${tokenIndex}]`, 64, tokenPattern),
    );
    if (new Set(promptTokens).size !== promptTokens.length) {
      throw new ProductError("PRESET_SCHEMA", `presets[${index}].promptTokens contains duplicates.`);
    }

    if (typeof input.includeMetadataBorder !== "boolean") {
      throw new ProductError("PRESET_SCHEMA", `presets[${index}].includeMetadataBorder must be boolean.`);
    }

    return {
      id,
      slot,
      label,
      stamp,
      promptTokens,
      route,
      includeMetadataBorder: input.includeMetadataBorder,
    };
  });

  return result.sort((a, b) => a.slot - b.slot);
}

export function parsePresetsJson(text: string): CapturePreset[] {
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch (error) {
    throw new ProductError("PRESET_JSON", `Preset configuration is invalid JSON: ${(error as Error).message}`);
  }
  return normalizePresets(parsed);
}

export function presetBySlot(presets: CapturePreset[], slot: number): CapturePreset {
  const preset = presets.find((candidate) => candidate.slot === slot);
  if (!preset) throw new ProductError("UNKNOWN_PRESET", `No capture preset is configured for slot ${slot}.`, { slot });
  return preset;
}
