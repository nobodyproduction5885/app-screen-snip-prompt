import type { Catalog, ExplanationResult, ExpansionResult, PromptBite } from "./types.ts";
export declare const MAX_INPUT_TOKENS = 64;
export declare const MAX_OUTPUT_BYTES: number;
export declare function expandTokens(catalog: Catalog, tokens: string[]): ExpansionResult;
export declare function explainTokens(catalog: Catalog, tokens: string[]): ExplanationResult;
export declare function findById(catalog: Catalog, id: string): PromptBite;
export declare function findByToken(catalog: Catalog, token: string): PromptBite;
