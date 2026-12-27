import { expandTokens, parseCatalogJson } from "@nobodyworld/agent-prompt-bites/dist/index.js";
import type { PromptExpansionContext } from "./contracts.ts";

export function expandPromptBites(catalogJson: string, promptTokens: string[]): PromptExpansionContext {
  const catalog = parseCatalogJson(catalogJson);
  const result = expandTokens(catalog, promptTokens);

  return {
    catalog: {
      id: result.catalog.id,
      version: result.catalog.version,
      revision: result.catalog.revision,
    },
    inputs: [...result.inputs],
    contributors: result.contributors.map((contributor) => ({
      inputToken: contributor.inputToken,
      id: contributor.id,
      version: contributor.version,
      status: contributor.status,
    })),
    warnings: [...result.warnings],
    expansion: result.expansion,
  };
}
