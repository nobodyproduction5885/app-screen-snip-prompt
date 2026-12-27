import { createHash } from "node:crypto";
export function canonicalJson(value) {
    if (value === null || typeof value === "string" || typeof value === "boolean") {
        return JSON.stringify(value);
    }
    if (typeof value === "number") {
        if (!Number.isFinite(value))
            throw new TypeError("Non-finite numbers are not canonical JSON.");
        return JSON.stringify(value);
    }
    if (Array.isArray(value))
        return `[${value.map(canonicalJson).join(",")}]`;
    const pairs = Object.keys(value)
        .sort()
        .map((key) => `${JSON.stringify(key)}:${canonicalJson(value[key])}`);
    return `{${pairs.join(",")}}`;
}
export function sha256Text(text) {
    return createHash("sha256").update(text, "utf8").digest("hex");
}
export function normalizeJson(value) {
    if (value === null || typeof value !== "object")
        return value;
    if (Array.isArray(value))
        return value.map(normalizeJson);
    const result = {};
    for (const key of Object.keys(value).sort())
        result[key] = normalizeJson(value[key]);
    return result;
}
