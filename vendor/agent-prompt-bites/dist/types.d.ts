export type BiteStatus = "active" | "deprecated" | "disabled";
export type JsonPrimitive = string | number | boolean | null;
export type JsonValue = JsonPrimitive | JsonValue[] | {
    [key: string]: JsonValue;
};
export interface PromptBite {
    id: string;
    version: string;
    status: BiteStatus;
    tokens: string[];
    description: string;
    expansion: string;
    conflicts: string[];
    metadata?: {
        [key: string]: JsonValue;
    };
}
export interface CatalogBase {
    schemaVersion: 1;
    id: string;
    version: string;
    entries: PromptBite[];
}
export interface Catalog extends CatalogBase {
    revision: string;
}
export interface Contributor {
    inputToken: string;
    id: string;
    version: string;
    status: BiteStatus;
}
export interface ExpansionResult {
    catalog: {
        id: string;
        version: string;
        revision: string;
    };
    inputs: string[];
    contributors: Contributor[];
    warnings: string[];
    expansion: string;
}
export interface ExplanationResult {
    catalog: {
        id: string;
        version: string;
        revision: string;
    };
    inputs: string[];
    contributors: Contributor[];
    warnings: string[];
    composition: {
        delimiter: "\n\n";
        expansionBytes: number;
    };
}
