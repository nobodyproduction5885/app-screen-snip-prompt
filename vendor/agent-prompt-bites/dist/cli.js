#!/usr/bin/env node
import process from "node:process";
import { Buffer } from "node:buffer";
import { asAppError, AppError } from "./errors.js";
import { exportCatalog, loadCatalog } from "./catalog.js";
import { expandTokens, explainTokens, findById, findByToken } from "./expand.js";
import { productId, productVersion } from "./index.js";
const commands = ["info", "list", "show", "expand", "validate", "explain", "export"];
const MAX_ENVELOPE_BYTES = 4 * 1024 * 1024;
function usage() {
    throw new AppError("CLI", "Usage: prompt-bites <info|list|show|expand|validate|explain|export> [--catalog FILE] [--id ID] [--token TOKEN ...].");
}
function parse(argv) {
    if (argv.length === 0)
        usage();
    const raw = argv[0];
    if (!commands.includes(raw))
        throw new AppError("CLI", `Unknown command: ${raw}.`);
    const command = raw;
    const options = { tokens: [] };
    for (let i = 1; i < argv.length; i += 1) {
        const flag = argv[i];
        if (flag !== "--catalog" && flag !== "--id" && flag !== "--token")
            throw new AppError("CLI", `Unknown argument: ${flag}.`);
        const value = argv[i + 1];
        if (!value || value.startsWith("--"))
            throw new AppError("CLI", `Missing value for ${flag}.`);
        i += 1;
        if (flag === "--token")
            options.tokens.push(value);
        else if (flag === "--catalog") {
            if (options.catalog !== undefined)
                throw new AppError("CLI", "--catalog may be supplied only once.");
            options.catalog = value;
        }
        else {
            if (options.id !== undefined)
                throw new AppError("CLI", "--id may be supplied only once.");
            options.id = value;
        }
    }
    return { command, options };
}
function requireCatalog(options) {
    if (!options.catalog)
        throw new AppError("CLI", "--catalog FILE is required for this command.");
    return options.catalog;
}
function noSelectors(options) {
    if (options.id !== undefined || options.tokens.length !== 0)
        throw new AppError("CLI", "This command does not accept --id or --token.");
}
function emit(command, result) {
    const text = `${JSON.stringify({ ok: true, command, result }, null, 2)}\n`;
    if (Buffer.byteLength(text, "utf8") > MAX_ENVELOPE_BYTES)
        throw new AppError("OUTPUT_LIMIT", `CLI output exceeds ${MAX_ENVELOPE_BYTES} bytes.`);
    process.stdout.write(text);
}
function emitError(command, error) {
    const body = { code: error.code, message: error.message };
    if (error.detail !== undefined)
        body.detail = error.detail;
    process.stdout.write(`${JSON.stringify({ ok: false, command, error: body }, null, 2)}\n`);
}
async function run(argv) {
    const { command, options } = parse(argv);
    if (command === "info") {
        if (options.catalog !== undefined || options.id !== undefined || options.tokens.length)
            throw new AppError("CLI", "info accepts no flags.");
        emit(command, {
            name: productId,
            version: productVersion,
            schemaVersion: 1,
            runtime: `node ${process.versions.node}`,
            network: "none",
            deterministic: true,
            commands,
            limits: { catalogBytes: 4194304, outputBytes: MAX_ENVELOPE_BYTES, inputTokens: 64 },
        });
        return;
    }
    const catalog = await loadCatalog(requireCatalog(options));
    if (command === "validate") {
        noSelectors(options);
        emit(command, { valid: true, id: catalog.id, version: catalog.version, revision: catalog.revision, entries: catalog.entries.length });
        return;
    }
    if (command === "list") {
        noSelectors(options);
        emit(command, {
            catalog: { id: catalog.id, version: catalog.version, revision: catalog.revision },
            entries: catalog.entries.map(({ id, version, status, tokens, description }) => ({ id, version, status, tokens, description })),
        });
        return;
    }
    if (command === "show") {
        if ((options.id === undefined) === (options.tokens.length === 0) || options.tokens.length > 1) {
            throw new AppError("CLI", "show requires exactly one selector: --id ID or --token TOKEN.");
        }
        const entry = options.id !== undefined ? findById(catalog, options.id) : findByToken(catalog, options.tokens[0]);
        emit(command, { catalog: { id: catalog.id, version: catalog.version, revision: catalog.revision }, entry });
        return;
    }
    if (command === "expand" || command === "explain") {
        if (options.id !== undefined)
            throw new AppError("CLI", `${command} does not accept --id.`);
        const result = command === "expand" ? expandTokens(catalog, options.tokens) : explainTokens(catalog, options.tokens);
        emit(command, result);
        return;
    }
    if (command === "export") {
        noSelectors(options);
        emit(command, { catalog: JSON.parse(exportCatalog(catalog)) });
        return;
    }
    usage();
}
const commandName = process.argv[2] ?? "help";
run(process.argv.slice(2)).catch((error) => {
    const fault = asAppError(error);
    emitError(commandName, fault);
    process.exitCode = fault.code === "INTERNAL" ? 1 : 2;
});
