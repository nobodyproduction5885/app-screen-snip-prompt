import assert from "node:assert/strict";
import test from "node:test";
import { createRoutingContext, serializeRoutingContext } from "../src/shared/context.ts";

const input = {
  preset: {
    id: "development",
    slot: 1,
    label: "Development",
    stamp: "FIX THIS",
    promptTokens: ["~cf"],
    route: "development",
    includeMetadataBorder: false,
  },
  origin: { kind: "screen-region" as const, displayId: "1", userLabel: null, applicationVerified: false as const },
  prompt: {
    catalog: { id: "catalog", version: "1.0.0", revision: "a".repeat(64) },
    inputs: ["~cf"],
    contributors: [{ inputToken: "~cf", id: "connector-first", version: "1.0.0", status: "active" as const }],
    warnings: [],
    expansion: "Use the connector first.",
  },
  cropSize: { width: 640, height: 480 },
  processedSize: { width: 640, height: 480 },
  metadataBorder: { present: false, width: 0, height: 0 },
};

test("routing context is deterministic and contains no implicit timestamp", () => {
  const first = serializeRoutingContext(createRoutingContext(input));
  const second = serializeRoutingContext(createRoutingContext(input));
  assert.equal(first, second);
  assert.equal(first.includes("timestamp"), false);
});

test("routing context records prompt identity and image geometry", () => {
  const context = createRoutingContext(input);
  assert.equal(context.schemaVersion, 2);
  assert.equal(context.preset.stamp, "FIX THIS");
  assert.equal(context.origin.applicationVerified, false);
  assert.equal(context.prompt.catalog.revision, "a".repeat(64));
  assert.equal(context.prompt.contributors[0]?.id, "connector-first");
  assert.deepEqual(context.image.crop, { width: 640, height: 480 });
});
