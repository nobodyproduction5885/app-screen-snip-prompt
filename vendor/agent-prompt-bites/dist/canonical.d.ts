import type { JsonValue } from "./types.ts";
export declare function canonicalJson(value: JsonValue): string;
export declare function sha256Text(text: string): string;
export declare function normalizeJson(value: JsonValue): JsonValue;
