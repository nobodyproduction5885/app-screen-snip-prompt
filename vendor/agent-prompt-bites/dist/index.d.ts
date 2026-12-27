export declare const productId = "agent-prompt-bites";
export declare const productVersion = "0.1.0";
export { AppError } from "./errors.ts";
export { catalogRevision, exportCatalog, loadCatalog, normalizeCatalog, parseCatalogJson } from "./catalog.ts";
export { expandTokens, explainTokens, findById, findByToken } from "./expand.ts";
export type { Catalog, CatalogBase, PromptBite, ExpansionResult, ExplanationResult, JsonValue } from "./types.ts";
