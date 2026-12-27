import { createHash } from "node:crypto";
import { readFile, stat } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const resourcesRoot = resolve(repoRoot, "release", "win-unpacked", "resources");
const appRoot = resolve(resourcesRoot, "app");
const mainPath = resolve(appRoot, "dist", "main", "main.js");
const preloadPath = resolve(appRoot, "dist", "main", "preload.cjs");
const compiledPresetsPath = resolve(appRoot, "dist", "main", "shared", "default-presets.js");
const embeddedRendererPath = resolve(appRoot, "dist", "main", "generated", "renderer-bundle.js");
const compiledCatalogPath = resolve(appRoot, "dist", "main", "generated", "prompt-catalog.js");
const promptEnginePath = resolve(
  appRoot,
  "node_modules",
  "@nobodyworld",
  "agent-prompt-bites",
  "dist",
  "index.js",
);

async function requireFile(path, label) {
  const info = await stat(path);
  if (!info.isFile() || info.size <= 0) {
    throw new Error(`${label} is missing or empty: ${path}`);
  }
  return info;
}

await requireFile(mainPath, "packaged Electron main");
await requireFile(preloadPath, "packaged sandboxed preload bridge");
await requireFile(compiledPresetsPath, "compiled default presets");
const embeddedInfo = await requireFile(embeddedRendererPath, "compiled embedded renderer");
await requireFile(compiledCatalogPath, "compiled prompt-bites catalog");
await requireFile(promptEnginePath, "upstream prompt-bites parser/expander");

const renderer = await import(pathToFileURL(embeddedRendererPath).href);
const html = renderer.EMBEDDED_RENDERER_HTML;
if (typeof html !== "string" || html.length === 0) {
  throw new Error("Compiled renderer has no embedded HTML.");
}
if (Buffer.byteLength(html, "utf8") !== renderer.EMBEDDED_RENDERER_BYTES) {
  throw new Error("Compiled renderer HTML byte count is inconsistent.");
}
if (
  createHash("sha256").update(html, "utf8").digest("hex") !==
  renderer.EMBEDDED_RENDERER_SHA256
) {
  throw new Error("Compiled renderer HTML SHA-256 is inconsistent.");
}
if (html.includes("./assets/") || /data:text\/javascript/i.test(html)) {
  throw new Error("Compiled renderer retains an external asset reference.");
}
if (!html.includes("data-source=") || !html.includes('<script type="module"')) {
  throw new Error("Compiled renderer has no inline Vite module source markers.");
}

const catalog = await import(pathToFileURL(compiledCatalogPath).href);
if (
  typeof catalog.EMBEDDED_PROMPT_CATALOG_TEXT !== "string" ||
  Buffer.byteLength(catalog.EMBEDDED_PROMPT_CATALOG_TEXT, "utf8") !==
    catalog.EMBEDDED_PROMPT_CATALOG_BYTES
) {
  throw new Error("Compiled prompt-bites catalog is missing or has inconsistent byte size.");
}
if (
  createHash("sha256")
    .update(catalog.EMBEDDED_PROMPT_CATALOG_TEXT, "utf8")
    .digest("hex") !== catalog.EMBEDDED_PROMPT_CATALOG_SHA256
) {
  throw new Error("Compiled prompt-bites catalog SHA-256 is inconsistent.");
}
if (!/^[0-9a-f]{64}$/.test(catalog.EMBEDDED_PROMPT_CATALOG_REVISION)) {
  throw new Error("Compiled prompt-bites catalog revision is invalid.");
}

process.stdout.write(
  [
    "PACKAGE_LAYOUT=PASS",
    `APP_ROOT=${appRoot}`,
    `MAIN=${mainPath}`,
    `PRELOAD=${preloadPath}`,
    `COMPILED_PRESETS=${compiledPresetsPath}`,
    `EMBEDDED_RENDERER=${embeddedRendererPath}`,
    `EMBEDDED_RENDERER_BYTES=${embeddedInfo.size}`,
    `COMPILED_PROMPT_CATALOG=${compiledCatalogPath}`,
    `PROMPT_ENGINE=${promptEnginePath}`,
  ].join("\n") + "\n",
);
