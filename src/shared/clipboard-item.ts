// One conceptual image entry with machine-readable context for explicit consumers.
// Deliberately no text/plain: browsers selected the old long JSON instead of the PNG.
export const CONTEXT_MIME = "web application/x.nobodyworld.screen-snip+json";

export function imageFirstClipboardTypes<T>(png: T, context: T): Record<string, T> {
  return { "image/png": png, [CONTEXT_MIME]: context };
}
