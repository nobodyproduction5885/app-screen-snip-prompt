import type { CapturePreset, PromptExpansionContext, RoutingContext, Size } from "./contracts.ts";

export interface RoutingContextInput {
  preset: CapturePreset;
  origin: RoutingContext["origin"];
  prompt: PromptExpansionContext;
  cropSize: Size;
  processedSize: Size;
  metadataBorder: {
    present: boolean;
    width: number;
    height: number;
  };
}

export function createRoutingContext(input: RoutingContextInput): RoutingContext {
  return {
    schemaVersion: 2,
    preset: {
      id: input.preset.id,
      slot: input.preset.slot,
      label: input.preset.label,
      stamp: input.preset.stamp,
    },
    route: input.preset.route,
    origin: { ...input.origin },
    prompt: {
      catalog: { ...input.prompt.catalog },
      inputs: [...input.prompt.inputs],
      contributors: input.prompt.contributors.map((contributor) => ({ ...contributor })),
      warnings: [...input.prompt.warnings],
      expansion: input.prompt.expansion,
    },
    image: {
      crop: { ...input.cropSize },
      processed: { ...input.processedSize },
      metadataBorder: { ...input.metadataBorder },
    },
  };
}

export function serializeRoutingContext(context: RoutingContext): string {
  return JSON.stringify(context);
}
