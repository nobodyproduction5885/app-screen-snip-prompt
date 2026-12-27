import {
  app,
  BrowserWindow,
  ClipboardItem,
  Menu,
  Tray,
  clipboard,
  desktopCapturer,
  dialog,
  nativeImage,
  globalShortcut,
  ipcMain,
  net,
  protocol,
  screen,
  session as electronSession,
} from "electron";
import type { ClipboardBookmark, Display, IpcMainInvokeEvent, NativeImage } from "electron";
import { createHash } from "node:crypto";
import { appendFileSync, mkdirSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { PNG } from "pngjs";
import { createRoutingContext, serializeRoutingContext } from "./shared/context.ts";
import { EMBEDDED_RENDERER_BYTES, EMBEDDED_RENDERER_HTML, EMBEDDED_RENDERER_SHA256 } from "./generated/renderer-bundle.ts";
import { EMBEDDED_PROMPT_CATALOG_TEXT } from "./generated/prompt-catalog.ts";
import { ProductError } from "./shared/errors.ts";
import { normalizeSelection, toPhysicalCrop } from "./shared/geometry.ts";
import { addMetadataBorder, sourcePixelsEqual } from "./shared/metadata-border.ts";
import { presetBySlot } from "./shared/presets.ts";
import { DEFAULT_PRESETS } from "./shared/default-presets.ts";
import { expandPromptBites } from "./shared/prompt-bites.ts";
import { CONTEXT_MIME, imageFirstClipboardTypes } from "./shared/clipboard-item.ts";
import { describeTrayShortcut } from "./shared/tray-status.ts";
import { trayIconPng } from "./shared/tray-icon.ts";
import { createStampLines, normalizeOriginLabel, stampMinimumWidth } from "./shared/quick-feedback.ts";
import type { CapturePreset, CaptureRegion, CaptureStage, DisplayCapture, Point } from "./shared/contracts.ts";

const here = dirname(fileURLToPath(import.meta.url));
const preloadPath = join(here, "preload.cjs");

const RENDERER_SCHEME = "screen-snip";
const RENDERER_URL = "screen-snip://renderer/";

protocol.registerSchemesAsPrivileged([
  {
    scheme: RENDERER_SCHEME,
    privileges: {
      standard: true,
      secure: true,
      supportFetchAPI: true,
      corsEnabled: true,
    },
  },
]);

const STAGE_CHANNEL = "screen-snip:stage";
const RENDERER_READY = "screen-snip:renderer-ready";
const COMPLETE_SELECTION = "screen-snip:complete-selection";
const SELECT_PRESET = "screen-snip:select-preset";
const CANCEL = "screen-snip:cancel";


const acceptanceMode = process.env.SCREEN_SNIP_PROMPT_ACCEPTANCE === "1";
const acceptanceLogPath = process.env.SCREEN_SNIP_PROMPT_ACCEPTANCE_LOG;
const acceptanceResultPath = process.env.SCREEN_SNIP_PROMPT_ACCEPTANCE_RESULT;
const acceptancePipeName = process.env.SCREEN_SNIP_PROMPT_ACCEPTANCE_PIPE;

interface Session {
  window: BrowserWindow;
  display: Display;
  screenshot: NativeImage;
  displayCapture: DisplayCapture;
  presets: CapturePreset[];
  clipboardBefore?: string | undefined;
  region?: CaptureRegion;
}

interface ClipboardVerification {
  types: string[];
  pngSHA256: string;
  contextSHA256: string;
  pngMatches: boolean;
  pngBytesExact: boolean;
  customContextMatches: boolean;
}

let session: Session | undefined;
let acceptanceControlServer: ReturnType<typeof createServer> | undefined;
let rendererProtocolRequests = 0;
// Session-only state: no disk persistence, browser event interception or clipboard watcher.
let lastOriginLabel = "";
let lastPresetSlot: number | undefined;
let statusTray: Tray | undefined;
let trayExitRequested = false;

function sha256(bytes: Buffer | string): string {
  return createHash("sha256").update(bytes).digest("hex");
}

function ensureParent(path: string): void {
  mkdirSync(dirname(path), { recursive: true });
}

function log(event: string, detail: Record<string, unknown>): void {
  const line = JSON.stringify({ event, ...detail });
  process.stdout.write(line + "\n");
  if (acceptanceLogPath) {
    ensureParent(acceptanceLogPath);
    appendFileSync(acceptanceLogPath, line + "\n", "utf8");
  }
}

function writeAcceptanceResult(result: Record<string, unknown>): void {
  if (!acceptanceResultPath) return;
  ensureParent(acceptanceResultPath);
  writeFileSync(acceptanceResultPath, JSON.stringify(result, null, 2) + "\n", "utf8");
}

async function payloadBytes(payload: Blob | ClipboardBookmark): Promise<Buffer> {
  if (payload instanceof Blob) {
    return Buffer.from(await payload.arrayBuffer());
  }
  return Buffer.from(JSON.stringify(payload), "utf8");
}

function decodedPngDigest(png: Buffer): string {
  const decoded = PNG.sync.read(png);
  return sha256(
    Buffer.concat([
      Buffer.from(String(decoded.width) + "x" + String(decoded.height) + "\0", "utf8"),
      decoded.data,
    ]),
  );
}

function pngPixelsEqual(left: Buffer, right: Buffer): boolean {
  const a = PNG.sync.read(left);
  const b = PNG.sync.read(right);
  return a.width === b.width && a.height === b.height && a.data.equals(b.data);
}

async function clipboardFingerprint(): Promise<string> {
  const items = await clipboard.read();
  const normalized: Array<{ types: string[]; payloads: Record<string, string> }> = [];
  for (const item of items) {
    const types = [...item.types].sort();
    const payloads: Record<string, string> = {};
    for (const type of types) {
      try {
        const bytes = await payloadBytes(await item.getType(type));
        payloads[type] = type === "image/png" ? decodedPngDigest(bytes) : sha256(bytes);
      } catch (error) {
        payloads[type] = "ERROR:" + (error instanceof Error ? error.name : "unknown");
      }
    }
    normalized.push({ types, payloads });
  }
  return sha256(JSON.stringify(normalized));
}

async function verifyClipboardRoundTrip(expectedPng: Buffer, expectedContext: string): Promise<ClipboardVerification> {
  const items = await clipboard.read();
  const item = items[0];
  if (!item) throw new ProductError("CLIPBOARD_VERIFY", "Clipboard readback returned no items.");

  const types = [...item.types].sort();
  for (const required of ["image/png", CONTEXT_MIME]) {
    if (!types.includes(required)) {
      throw new ProductError("CLIPBOARD_VERIFY", "Clipboard readback is missing " + required + ".", { types });
    }
  }

  const pngPayload = await item.getType("image/png");
  const customPayload = await item.getType(CONTEXT_MIME);
  if (!(pngPayload instanceof Blob) || !(customPayload instanceof Blob)) {
    throw new ProductError("CLIPBOARD_VERIFY", "Clipboard readback returned an unexpected non-Blob payload.");
  }

  const png = Buffer.from(await pngPayload.arrayBuffer());
  const customContext = await customPayload.text();

  return {
    types,
    pngSHA256: sha256(png),
    contextSHA256: sha256(customContext),
    pngMatches: pngPixelsEqual(png, expectedPng),
    pngBytesExact: png.equals(expectedPng),
    customContextMatches: customContext === expectedContext,
  };
}

async function closeSession(): Promise<void> {
  const active = session;
  session = undefined;
  if (!active || active.window.isDestroyed()) return;

  await new Promise<void>((resolve) => {
    active.window.once("closed", resolve);
    active.window.destroy();
  });
}

function ensureSender(event: IpcMainInvokeEvent): Session {
  if (!session || session.window.isDestroyed() || event.sender.id !== session.window.webContents.id) {
    throw new ProductError("INVALID_SESSION", "Capture request did not originate from the active overlay.");
  }
  return session;
}

async function loadPresets(): Promise<CapturePreset[]> {
  return DEFAULT_PRESETS.map((preset) => ({
    ...preset,
    promptTokens: [...preset.promptTokens],
  }));
}

function loadPromptCatalog(): string {
  return EMBEDDED_PROMPT_CATALOG_TEXT;
}

function displayPayload(display: Display, screenshot: NativeImage): DisplayCapture {
  const pixelSize = screenshot.getSize();
  return {
    displayId: String(display.id),
    bounds: {
      x: display.bounds.x,
      y: display.bounds.y,
      width: display.bounds.width,
      height: display.bounds.height,
    },
    dipSize: {
      width: display.size.width,
      height: display.size.height,
    },
    pixelSize,
    scaleFactor: display.scaleFactor,
  };
}

async function captureDisplayAtCursor(): Promise<{ display: Display; screenshot: NativeImage }> {
  const cursor = screen.getCursorScreenPoint();
  const display = screen.getDisplayNearestPoint(cursor);
  const requested = {
    width: Math.max(1, Math.round(display.size.width * display.scaleFactor)),
    height: Math.max(1, Math.round(display.size.height * display.scaleFactor)),
  };
  const sources = await desktopCapturer.getSources({
    types: ["screen"],
    thumbnailSize: requested,
    fetchWindowIcons: false,
  });
  const source = sources.find((candidate) => candidate.display_id === String(display.id))
    ?? (sources.length === 1 ? sources[0] : undefined);
  if (!source) {
    throw new ProductError("DISPLAY_CAPTURE_UNAVAILABLE", "No desktop capture source matched the display under the cursor.", {
      displayId: String(display.id),
      sourceDisplayIds: sources.map((candidate) => candidate.display_id),
    });
  }
  if (source.thumbnail.isEmpty()) {
    throw new ProductError("DISPLAY_CAPTURE_EMPTY", "Electron returned an empty display capture.");
  }
  return { display, screenshot: source.thumbnail };
}

function observeRendererNavigation(window: BrowserWindow): void {
  if (!acceptanceMode) return;

  const contents = window.webContents;
  const webContentsId = contents.id;
  log("renderer-window-session", {
    webContentsId,
    isDefaultSession: contents.session === electronSession.defaultSession,
    protocolHandled: contents.session.protocol.isProtocolHandled(RENDERER_SCHEME),
  });

  contents.on("did-start-loading", () => {
    log("renderer-navigation-started", { webContentsId });
  });
  contents.on("did-stop-loading", () => {
    log("renderer-navigation-stopped", { webContentsId });
  });
  contents.on("did-finish-load", () => {
    log("renderer-navigation-finished", {
      webContentsId,
      expectedUrl: contents.getURL() === RENDERER_URL,
    });
  });
  contents.on("did-fail-load", (_event, errorCode, errorDescription, validatedURL, isMainFrame) => {
    log("renderer-navigation-failed", {
      webContentsId,
      errorCode,
      errorDescription,
      isMainFrame,
      expectedUrl: validatedURL === RENDERER_URL,
    });
  });
  contents.on("did-fail-provisional-load", (_event, errorCode, errorDescription, validatedURL, isMainFrame) => {
    log("renderer-provisional-failure", {
      webContentsId,
      errorCode,
      errorDescription,
      isMainFrame,
      expectedUrl: validatedURL === RENDERER_URL,
    });
  });
  contents.on("preload-error", (_event, _path, error) => {
    log("renderer-preload-error", {
      webContentsId,
      message: error.message.slice(0, 240),
    });
  });
  contents.on("console-message", ({ level, message }) => {
    if (level !== "error") return;
    log("renderer-console-error", {
      webContentsId,
      message: message.slice(0, 240),
    });
  });
  contents.on("render-process-gone", (_event, details) => {
    log("renderer-process-gone", {
      webContentsId,
      reason: details.reason,
      exitCode: details.exitCode,
    });
  });
}

function createOverlay(display: Display): BrowserWindow {
  return new BrowserWindow({
    x: display.bounds.x,
    y: display.bounds.y,
    width: display.bounds.width,
    height: display.bounds.height,
    frame: false,
    show: false,
    resizable: false,
    movable: false,
    minimizable: false,
    maximizable: false,
    fullscreenable: false,
    skipTaskbar: true,
    alwaysOnTop: true,
    backgroundColor: "#000000",
    webPreferences: {
      preload: preloadPath,
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });
}

async function beginCapture(): Promise<void> {
  await closeSession();
  const [captured, presets, clipboardBefore] = await Promise.all([
    captureDisplayAtCursor(),
    loadPresets(),
    acceptanceMode ? clipboardFingerprint() : Promise.resolve(undefined),
  ]);
  // Tray Exit can be requested while async screen capture is in flight.
  // Do not create a fresh overlay after the operator chose Exit.
  if (trayExitRequested) return;
  const window = createOverlay(captured.display);
  observeRendererNavigation(window);
  const displayCapture = displayPayload(captured.display, captured.screenshot);
  session = {
    window,
    display: captured.display,
    screenshot: captured.screenshot,
    displayCapture,
    presets,
    clipboardBefore,
  };

  const windowId = window.id;
  window.on("closed", () => {
    if (session?.window === window) session = undefined;
    log("capture-window-closed", { windowId });
  });
  const requestsBeforeNavigation = rendererProtocolRequests;
  log("renderer-load", {
    packaged: app.isPackaged,
    mode: "embedded-protocol",
    bytes: EMBEDDED_RENDERER_BYTES,
    sha256: EMBEDDED_RENDERER_SHA256,
    url: RENDERER_URL,
    appPath: app.getAppPath(),
    resourcesPath: process.resourcesPath,
  });

  try {
    await window.loadURL(RENDERER_URL);
    log("renderer-navigation-resolved", {
      webContentsId: window.webContents.id,
      handlerRequests: rendererProtocolRequests - requestsBeforeNavigation,
    });
  } catch (error) {
    log("renderer-navigation-rejected", {
      webContentsId: window.webContents.id,
      handlerRequests: rendererProtocolRequests - requestsBeforeNavigation,
      code: error instanceof Error && "code" in error ? String(error.code) : "UNKNOWN",
      message: error instanceof Error ? error.message.slice(0, 240) : String(error).slice(0, 240),
      destroyed: window.isDestroyed(),
    });

    // A probe runs only after a failed real navigation. It cannot prime the
    // custom-protocol session or create a false native-acceptance success.
    if (acceptanceMode) {
      try {
        const probe = await net.fetch(RENDERER_URL, {
          signal: AbortSignal.timeout(8000),
        });
        const body = await probe.text();
        log("renderer-protocol-probe", {
          status: probe.status,
          matchedBytes: Buffer.byteLength(body, "utf8") === EMBEDDED_RENDERER_BYTES,
          matchedDigest: sha256(body) === EMBEDDED_RENDERER_SHA256,
          contentType: probe.headers.get("content-type") === "text/html; charset=utf-8",
        });
      } catch (probeError) {
        log("renderer-protocol-probe", {
          status: "ERROR",
          message: probeError instanceof Error
            ? probeError.message.slice(0, 240)
            : String(probeError).slice(0, 240),
        });
      }
    }

    throw error;
  }
}

ipcMain.handle(RENDERER_READY, async (event) => {
  const active = ensureSender(event);
  const stage: CaptureStage = {
    stage: "select",
    screenshotDataUrl: active.screenshot.toDataURL(),
    display: active.displayCapture,
  };
  active.window.webContents.send(STAGE_CHANNEL, stage);
  active.window.show();
  active.window.focus();
  log("capture-started", {
    displayId: active.displayCapture.displayId,
    dipSize: active.displayCapture.dipSize,
    pixelSize: active.displayCapture.pixelSize,
    scaleFactor: active.displayCapture.scaleFactor,
  });
  return { ok: true };
});

async function writeClipboard(png: Buffer, contextJson: string): Promise<void> {
  const pngBlob = new Blob([new Uint8Array(png)], { type: "image/png" });
  const contextBlob = new Blob([contextJson], { type: CONTEXT_MIME });
  // One image-first clipboard entry: ordinary paste targets should prefer PNG,
  // rather than choosing the old multi-kilobyte text/plain JSON alternative.
  // A compatible consumer can explicitly read the same entry's custom JSON MIME.
  await clipboard.write([
    new ClipboardItem(imageFirstClipboardTypes(pngBlob, contextBlob)),
  ]);
}

ipcMain.handle(COMPLETE_SELECTION, async (event, payload: { start: Point; end: Point }) => {
  const active = ensureSender(event);
  const region = normalizeSelection(payload.start, payload.end, active.displayCapture.dipSize);
  active.region = region;
  const crop = toPhysicalCrop(region, active.displayCapture.dipSize, active.displayCapture.pixelSize);
  const preview = active.screenshot.crop(crop);
  const stage: CaptureStage = {
    stage: "preset",
    previewDataUrl: preview.toDataURL(),
    presets: active.presets,
    originLabel: lastOriginLabel,
    ...(lastPresetSlot === undefined ? {} : { lastPresetSlot }),
  };
  active.window.webContents.send(STAGE_CHANNEL, stage);
  log("selection-complete", { region, crop, previewSize: preview.getSize() });
  return { ok: true };
});

ipcMain.handle(SELECT_PRESET, async (event, input: { slot: number; originLabel: string }) => {
  const active = ensureSender(event);
  try {
    if (!input || typeof input !== "object" || !Number.isInteger(input.slot)) {
      throw new ProductError("PRESET_SELECTION", "Select a numbered feedback preset.");
    }
    const originLabel = normalizeOriginLabel(input.originLabel);
    if (!active.region) throw new ProductError("SELECTION_REQUIRED", "Select a capture region before choosing a preset.");
    const preset = presetBySlot(active.presets, input.slot);
    const prompt = expandPromptBites(loadPromptCatalog(), preset.promptTokens);
    const crop = toPhysicalCrop(active.region, active.displayCapture.dipSize, active.displayCapture.pixelSize);
    const image = active.screenshot.crop(crop);
    const cropSize = image.getSize();
    const cropPng = image.toPNG();

    let processedPng = cropPng;
    let processedSize = { ...cropSize };
    let metadataBorder = { present: false, width: 0, height: 0 };

    if (preset.includeMetadataBorder) {
      const stampLines = createStampLines(preset, originLabel, active.displayCapture.displayId, cropSize);
      const rendered = addMetadataBorder(cropPng, stampLines, {
        minWidth: stampMinimumWidth(stampLines),
      });
      if (!sourcePixelsEqual(cropPng, rendered.png)) {
        throw new ProductError("PIXEL_PRESERVATION", "Metadata border changed decoded source pixels.");
      }
      processedPng = rendered.png;
      processedSize = {
        width: rendered.border.width,
        height: rendered.sourceRect.height + rendered.border.height,
      };
      metadataBorder = {
        present: true,
        width: rendered.border.width,
        height: rendered.border.height,
      };
    }

    const context = createRoutingContext({
      preset,
      origin: {
        kind: "screen-region",
        displayId: active.displayCapture.displayId,
        userLabel: originLabel || null,
        applicationVerified: false,
      },
      prompt,
      cropSize,
      processedSize,
      metadataBorder,
    });
    const contextJson = serializeRoutingContext(context);
    await writeClipboard(processedPng, contextJson);

    let clipboardVerification: ClipboardVerification | undefined;
    if (acceptanceMode) {
      clipboardVerification = await verifyClipboardRoundTrip(processedPng, contextJson);
      if (
        !clipboardVerification.pngMatches ||
        !clipboardVerification.customContextMatches
      ) {
        throw new ProductError("CLIPBOARD_VERIFY", "Clipboard readback did not match the written PNG/context.", {
          clipboardVerification,
        });
      }
      writeAcceptanceResult({
        schemaVersion: 2,
        status: "PASS",
        clipboard: clipboardVerification,
        context,
        output: {
          pngSHA256: sha256(processedPng),
          pngBytes: processedPng.byteLength,
        },
      });
    }

    lastOriginLabel = originLabel;
    lastPresetSlot = preset.slot;
    log("capture-complete", {
      preset: preset.id,
      route: preset.route,
      catalogRevision: prompt.catalog.revision,
      cropSize,
      processedSize,
      metadataBorder,
      clipboardVerified: clipboardVerification !== undefined,
    });
    await closeSession();
    return { ok: true };
  } catch (error) {
    log("capture-error", {
      code: error instanceof ProductError ? error.code : "INTERNAL",
      message: error instanceof Error ? error.message : String(error),
    });
    throw error;
  }
});

ipcMain.handle(CANCEL, async (event) => {
  const active = ensureSender(event);
  let clipboardUnchanged: boolean | undefined;
  if (acceptanceMode && active.clipboardBefore) {
    clipboardUnchanged = (await clipboardFingerprint()) === active.clipboardBefore;
  }
  log("capture-cancelled", { clipboardUnchanged });
  await closeSession();
  return { ok: true };
});

async function triggerCapture(source: "global-shortcut" | "acceptance-control" | "tray"): Promise<void> {
  if (trayExitRequested) return;
  log("capture-trigger", { source });
  try {
    await beginCapture();
  } catch (error) {
    log("capture-error", {
      code: error instanceof ProductError ? error.code : "INTERNAL",
      message: error instanceof Error ? error.message : String(error),
      source,
    });
    await closeSession();
  }
}

async function handleAcceptanceCommand(command: string): Promise<void> {
  log("acceptance-command", { command });

  if (command === "trigger-capture") {
    await triggerCapture("acceptance-control");
    return;
  }

  if (command === "quit") {
    globalShortcut.unregisterAll();
    await closeSession();
    log("acceptance-quit", { cleanup: "PASS" });
    const server = acceptanceControlServer;
    acceptanceControlServer = undefined;
    server?.close();
    app.exit(0);
    return;
  }

  log("acceptance-command-error", { command, message: "Unknown acceptance command." });
}

function startAcceptanceControl(): void {
  if (!acceptanceMode || !acceptancePipeName) return;

  if (process.platform !== "win32") {
    log("acceptance-control-error", {
      message: "Acceptance named-pipe control is Windows-only.",
    });
    app.exit(3);
    return;
  }

  const pipePath = "\\\\.\\pipe\\" + acceptancePipeName;
  const server = createServer((socket) => {
    socket.setEncoding("utf8");
    let pending = "";

    socket.on("data", (chunk) => {
      pending += chunk;
      const newline = pending.indexOf("\n");
      if (newline < 0) return;

      const command = pending.slice(0, newline).trim();
      pending = pending.slice(newline + 1);
      socket.end();

      void handleAcceptanceCommand(command).catch((error: unknown) => {
        log("acceptance-control-error", {
          command,
          message: error instanceof Error ? error.message : String(error),
        });
      });
    });
  });

  server.on("error", (error) => {
    log("acceptance-control-error", { message: error.message });
  });

  server.listen(pipePath, () => {
    log("acceptance-control", { ready: true, pipeName: acceptancePipeName });
  });

  acceptanceControlServer = server;
}

function registerRendererProtocol(): void {
  protocol.handle(RENDERER_SCHEME, (request) => {
    rendererProtocolRequests += 1;
    try {
      const url = new URL(request.url);
      const expected =
        url.protocol === RENDERER_SCHEME + ":" &&
        url.host === "renderer" &&
        url.pathname === "/" &&
        url.search === "" &&
        url.hash === "";

      if (acceptanceMode) {
        log("renderer-protocol-request", {
          requestNumber: rendererProtocolRequests,
          expected,
          method: request.method,
          status: expected ? 200 : 404,
        });
      }

      if (!expected) {
        return new Response("Not found", {
          status: 404,
          headers: { "content-type": "text/plain; charset=utf-8" },
        });
      }

      return new Response(EMBEDDED_RENDERER_HTML, {
        status: 200,
        headers: {
          "content-type": "text/html; charset=utf-8",
          "cache-control": "no-store",
        },
      });
    } catch (error) {
      if (acceptanceMode) {
        log("renderer-protocol-handler-error", {
          message: error instanceof Error ? error.message.slice(0, 240) : String(error).slice(0, 240),
        });
      }
      throw error;
    }
  });

  const handled = protocol.isProtocolHandled(RENDERER_SCHEME);
  log("renderer-protocol", {
    url: RENDERER_URL,
    bytes: EMBEDDED_RENDERER_BYTES,
    sha256: EMBEDDED_RENDERER_SHA256,
    handled,
  });
  if (!handled) {
    throw new Error("In-memory renderer protocol registration did not take effect.");
  }
}

function createTrayIcon(): NativeImage {
  const icon = nativeImage.createFromBuffer(trayIconPng());
  if (icon.isEmpty()) throw new Error("Tray icon could not be generated.");
  return icon;
}

async function exitFromTray(): Promise<void> {
  if (trayExitRequested) return;
  trayExitRequested = true;
  try {
    globalShortcut.unregisterAll();
    await closeSession();
    // A process exit cannot be declared PASS from inside a still-running process.
    log("tray-exit", { state: "EXIT_REQUESTED", captureClosed: true });
  } catch (error) {
    log("tray-exit", {
      state: "CLEANUP_FAILED",
      message: error instanceof Error ? error.message.slice(0, 240) : "unknown",
    });
  } finally {
    try { statusTray?.destroy(); } catch { /* The app must still exit. */ }
    statusTray = undefined;
    app.quit();
  }
}

function installTray(shortcut: { accelerator: string; registered: boolean }): void {
  // The acceptance harness keeps its original controlled, headless lifecycle.
  if (acceptanceMode) return;
  const labels = describeTrayShortcut(shortcut);
  const tray = new Tray(createTrayIcon());
  // Claim teardown ownership immediately even if menu initialization fails.
  statusTray = tray;
  tray.setToolTip(labels.tooltip);
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: "Screen Snip Prompt", enabled: false },
    { label: labels.shortcut, enabled: false },
    { type: "separator" },
    { label: labels.capture, click: () => { void triggerCapture("tray"); } },
    { type: "separator" },
    { label: "Exit Screen Snip Prompt", click: () => { void exitFromTray(); } },
  ]));
  tray.on("double-click", () => { void triggerCapture("tray"); });
  log("tray-ready", { shortcutRegistered: shortcut.registered });
}

function registerShortcut(): { accelerator: string; registered: boolean } {
  const accelerator = process.env.SCREEN_SNIP_PROMPT_HOTKEY ?? "Alt+Shift+S";
  let registered = false;
  try {
    registered = globalShortcut.register(accelerator, () => {
      void triggerCapture("global-shortcut");
    });
  } catch (error) {
    // No environment-defined accelerator text or private message is retained.
    log("global-shortcut-error", {
      code: "REGISTRATION_THROW",
      errorType: error instanceof Error ? error.name.slice(0, 40) : "unknown",
    });
  }
  log("global-shortcut", { accelerator, registered });
  if (!registered && process.env.SCREEN_SNIP_PROMPT_REQUIRE_HOTKEY === "1") {
    app.exit(2);
  }
  return { accelerator, registered };
}

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  log("single-instance", { acquired: false, resourcesPath: process.resourcesPath });
  app.quit();
} else {
  app.on("second-instance", (_event, commandLine) => {
    log("second-instance", { blocked: true, commandLine });
  });

  app.whenReady().then(() => {
    log("single-instance", { acquired: true, resourcesPath: process.resourcesPath });
    registerRendererProtocol();
    const shortcut = registerShortcut();
    startAcceptanceControl();
    if (!acceptanceMode) {
      try {
        installTray(shortcut);
      } catch (error) {
        log("tray-error", {
          code: "TRAY_INITIALIZATION_FAILED",
          errorType: error instanceof Error ? error.name.slice(0, 40) : "unknown",
        });
        try {
          dialog.showErrorBox(
            "Screen Snip Prompt",
            "The notification-area control could not start. Screen Snip Prompt will exit rather than run invisibly.",
          );
        } finally {
          // Even a failed native dialog must not leave a resident invisible app.
          app.quit();
        }
      }
    }
  }).catch((error: unknown) => {
    log("startup-error", {
      message: error instanceof Error ? error.message : String(error),
    });
    app.exit(1);
  });

  app.on("will-quit", () => {
    globalShortcut.unregisterAll();
    protocol.unhandle(RENDERER_SCHEME);
    try {
      statusTray?.destroy();
    } catch {
      log("tray-cleanup-error", { code: "DESTROY_FAILED" });
    } finally {
      statusTray = undefined;
    }
    acceptanceControlServer?.close();
    void closeSession();
  });

  app.on("window-all-closed", () => {
    // The utility is hotkey-driven and remains resident with no visible window.
  });
}
