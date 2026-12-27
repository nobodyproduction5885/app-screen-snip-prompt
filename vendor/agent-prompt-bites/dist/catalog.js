import { readFile } from "node:fs/promises";
import { Buffer } from "node:buffer";
import { AppError } from "./errors.js";
import { canonicalJson, normalizeJson, sha256Text } from "./canonical.js";
export const MAX_CATALOG_BYTES = 4 * 1024 * 1024;
export const MAX_ENTRIES = 512;
export const MAX_TOKENS_PER_ENTRY = 16;
export const MAX_CONFLICTS_PER_ENTRY = 32;
export const MAX_EXPANSION_BYTES = 64 * 1024;
export const MAX_METADATA_BYTES = 16 * 1024;
const slugPattern = /^[a-z0-9][a-z0-9-]{0,63}$/;
const tokenPattern = /^[a-z0-9~][a-z0-9._:~-]{0,63}$/;
const semverPattern = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$/;
const digestPattern = /^[0-9a-f]{64}$/;
const statuses = new Set(["active", "deprecated", "disabled"]);
function object(value, context) {
    if (value === null || typeof value !== "object" || Array.isArray(value)) {
        throw new AppError("CATALOG_SCHEMA", `${context} must be an object.`);
    }
    return value;
}
function exactKeys(value, allowed, context) {
    const allow = new Set(allowed);
    const unknown = Object.keys(value).filter((key) => !allow.has(key));
    if (unknown.length) {
        throw new AppError("CATALOG_SCHEMA", `${context} contains unknown fields.`, { fields: unknown.sort() });
    }
}
function text(value, context, max, pattern) {
    if (typeof value !== "string" || value.length === 0 || value.length > max) {
        throw new AppError("CATALOG_SCHEMA", `${context} must be a nonempty string of at most ${max} characters.`);
    }
    if (value.includes("\u0000"))
        throw new AppError("CATALOG_SCHEMA", `${context} may not contain NUL.`);
    if (pattern && !pattern.test(value))
        throw new AppError("CATALOG_SCHEMA", `${context} has invalid format.`, { value });
    return value;
}
function stringArray(value, context, maxItems, pattern) {
    if (!Array.isArray(value) || value.length === 0 || value.length > maxItems) {
        throw new AppError("CATALOG_SCHEMA", `${context} must contain 1-${maxItems} strings.`);
    }
    const normalized = value.map((item, index) => text(item, `${context}[${index}]`, 64, pattern));
    if (new Set(normalized).size !== normalized.length) {
        throw new AppError("CATALOG_SCHEMA", `${context} contains duplicates.`);
    }
    return [...normalized].sort();
}
function optionalStringArray(value, context, maxItems) {
    if (value === undefined)
        return [];
    if (!Array.isArray(value) || value.length > maxItems) {
        throw new AppError("CATALOG_SCHEMA", `${context} must contain at most ${maxItems} IDs.`);
    }
    const normalized = value.map((item, index) => text(item, `${context}[${index}]`, 64, slugPattern));
    if (new Set(normalized).size !== normalized.length) {
        throw new AppError("CATALOG_SCHEMA", `${context} contains duplicates.`);
    }
    return [...normalized].sort();
}
function jsonValue(value, context, depth = 0) {
    if (depth > 8)
        throw new AppError("CATALOG_SCHEMA", `${context} exceeds maximum metadata depth.`);
    if (value === null || typeof value === "string" || typeof value === "boolean")
        return value;
    if (typeof value === "number") {
        if (!Number.isFinite(value))
            throw new AppError("CATALOG_SCHEMA", `${context} contains a non-finite number.`);
        return value;
    }
    if (Array.isArray(value))
        return value.map((item, index) => jsonValue(item, `${context}[${index}]`, depth + 1));
    if (typeof value === "object") {
        const result = {};
        for (const [key, item] of Object.entries(value)) {
            if (!key || key.length > 64)
                throw new AppError("CATALOG_SCHEMA", `${context} contains an invalid metadata key.`);
            result[key] = jsonValue(item, `${context}.${key}`, depth + 1);
        }
        return normalizeJson(result);
    }
    throw new AppError("CATALOG_SCHEMA", `${context} must contain JSON-compatible values.`);
}
function normalizeEntry(value, index) {
    const entry = object(value, `entries[${index}]`);
    exactKeys(entry, ["id", "version", "status", "tokens", "description", "expansion", "conflicts", "metadata"], `entries[${index}]`);
    const id = text(entry.id, `entries[${index}].id`, 64, slugPattern);
    const version = text(entry.version, `entries[${index}].version`, 64, semverPattern);
    if (typeof entry.status !== "string" || !statuses.has(entry.status)) {
        throw new AppError("CATALOG_SCHEMA", `entries[${index}].status must be active, deprecated, or disabled.`);
    }
    const tokens = stringArray(entry.tokens, `entries[${index}].tokens`, MAX_TOKENS_PER_ENTRY, tokenPattern);
    const description = text(entry.description, `entries[${index}].description`, 1024);
    const expansion = text(entry.expansion, `entries[${index}].expansion`, MAX_EXPANSION_BYTES);
    if (Buffer.byteLength(expansion, "utf8") > MAX_EXPANSION_BYTES) {
        throw new AppError("CATALOG_SCHEMA", `entries[${index}].expansion exceeds ${MAX_EXPANSION_BYTES} UTF-8 bytes.`);
    }
    const conflicts = optionalStringArray(entry.conflicts, `entries[${index}].conflicts`, MAX_CONFLICTS_PER_ENTRY);
    if (conflicts.includes(id))
        throw new AppError("CATALOG_SCHEMA", `entries[${index}] cannot conflict with itself.`);
    let metadata;
    if (entry.metadata !== undefined) {
        const parsed = jsonValue(entry.metadata, `entries[${index}].metadata`);
        if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
            throw new AppError("CATALOG_SCHEMA", `entries[${index}].metadata must be an object.`);
        }
        if (Buffer.byteLength(canonicalJson(parsed), "utf8") > MAX_METADATA_BYTES) {
            throw new AppError("CATALOG_SCHEMA", `entries[${index}].metadata exceeds ${MAX_METADATA_BYTES} bytes.`);
        }
        metadata = parsed;
    }
    const result = {
        id,
        version,
        status: entry.status,
        tokens,
        description,
        expansion,
        conflicts,
    };
    if (metadata !== undefined)
        result.metadata = metadata;
    return result;
}
function identityView(catalog) {
    return {
        schemaVersion: catalog.schemaVersion,
        id: catalog.id,
        version: catalog.version,
        entries: catalog.entries,
    };
}
export function catalogRevision(catalog) {
    return sha256Text(canonicalJson(identityView(catalog)));
}
export function normalizeCatalog(value) {
    const input = object(value, "catalog");
    exactKeys(input, ["schemaVersion", "id", "version", "revision", "entries"], "catalog");
    if (input.schemaVersion !== 1)
        throw new AppError("CATALOG_SCHEMA", "catalog.schemaVersion must equal 1.");
    const id = text(input.id, "catalog.id", 64, slugPattern);
    const version = text(input.version, "catalog.version", 64, semverPattern);
    if (!Array.isArray(input.entries) || input.entries.length === 0 || input.entries.length > MAX_ENTRIES) {
        throw new AppError("CATALOG_SCHEMA", `catalog.entries must contain 1-${MAX_ENTRIES} entries.`);
    }
    const entries = input.entries.map(normalizeEntry).sort((a, b) => a.id.localeCompare(b.id));
    const ids = new Set();
    const tokenOwners = new Map();
    for (const entry of entries) {
        if (ids.has(entry.id))
            throw new AppError("DUPLICATE_BITE", `Duplicate bite id: ${entry.id}.`, { id: entry.id });
        ids.add(entry.id);
        for (const token of entry.tokens) {
            const prior = tokenOwners.get(token);
            if (prior !== undefined) {
                throw new AppError("AMBIGUOUS_TOKEN", `Token ${token} resolves to multiple bites.`, { token, ids: [prior, entry.id].sort() });
            }
            tokenOwners.set(token, entry.id);
        }
    }
    for (const entry of entries) {
        const missing = entry.conflicts.filter((conflict) => !ids.has(conflict));
        if (missing.length)
            throw new AppError("CATALOG_SCHEMA", `Bite ${entry.id} names unknown conflicts.`, { ids: missing });
    }
    const base = { schemaVersion: 1, id, version, entries };
    const revision = catalogRevision(base);
    if (input.revision !== undefined) {
        const supplied = text(input.revision, "catalog.revision", 64, digestPattern);
        if (supplied !== revision) {
            throw new AppError("REVISION_MISMATCH", "Catalog revision does not match canonical content.", { supplied, computed: revision });
        }
    }
    return { ...base, revision };
}
export function parseCatalogJson(textValue) {
    if (Buffer.byteLength(textValue, "utf8") > MAX_CATALOG_BYTES) {
        throw new AppError("CATALOG_LIMIT", `Catalog exceeds ${MAX_CATALOG_BYTES} bytes.`);
    }
    let parsed;
    try {
        parsed = JSON.parse(textValue);
    }
    catch (error) {
        throw new AppError("CATALOG_JSON", `Catalog is not valid JSON: ${error.message}`);
    }
    return normalizeCatalog(parsed);
}
export async function loadCatalog(path) {
    let bytes;
    try {
        bytes = await readFile(path);
    }
    catch (error) {
        throw new AppError("CATALOG_IO", `Cannot read catalog: ${error.message}`);
    }
    return parseCatalogJson(bytes.toString("utf8"));
}
export function exportCatalog(catalog) {
    const document = {
        schemaVersion: 1,
        id: catalog.id,
        version: catalog.version,
        revision: catalog.revision,
        entries: catalog.entries,
    };
    return `${JSON.stringify(document, null, 2)}\n`;
}
