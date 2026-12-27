import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { copyFile, mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

const embedScript = new URL("../scripts/embed-renderer.mjs", import.meta.url);

async function embedFixture(html, assets) {
  const root = await mkdtemp(join(tmpdir(), "screen-snip-embed-test-"));
  try {
    const scripts = join(root, "scripts");
    const renderer = join(root, "dist", "renderer");
    await mkdir(scripts, { recursive: true });
    await mkdir(join(renderer, "assets"), { recursive: true });
    await copyFile(embedScript, join(scripts, "embed-renderer.mjs"));
    await writeFile(join(renderer, "index.html"), html, "utf8");

    for (const [relative, content] of Object.entries(assets)) {
      await writeFile(join(renderer, relative), content, "utf8");
    }

    const output = execFileSync(
      process.execPath,
      [join(scripts, "embed-renderer.mjs")],
      { encoding: "utf8", timeout: 20_000 },
    );
    assert.match(output, /^EMBED_RENDERER=PASS$/m);

    const generated = await readFile(
      join(root, "src", "generated", "renderer-bundle.ts"),
      "utf8",
    );
    const htmlLiteral = generated.match(/^export const EMBEDDED_RENDERER_HTML = (.*);$/m);
    assert.ok(htmlLiteral, "generated module must contain embedded HTML");

    return {
      generated,
      html: JSON.parse(htmlLiteral[1]),
    };
  } finally {
    await rm(root, { recursive: true, force: true });
  }
}

test("embeds Vite CSS and module JS without interpreting dollar replacement tokens", async () => {
  const html = [
    "<!doctype html><html><head>",
    '<link rel="stylesheet" crossorigin href="./assets/index-abc.css">',
    "</head><body><div id=\"root\"></div>",
    '<script type="module" crossorigin src="./assets/index-abc.js"></script>',
    "</body></html>",
  ].join("");

  const dollarTokens = ["$&", "$'", "$`", "$$"];
  const js = `const tokens=${JSON.stringify([...dollarTokens, "</script>"])};document.querySelector("#root").textContent=tokens.join("|");`;
  const css = `body::after{content:${JSON.stringify(dollarTokens.join(" "))}}`;

  const embedded = await embedFixture(html, {
    "assets/index-abc.js": js,
    "assets/index-abc.css": css,
  });

  for (const token of dollarTokens) {
    assert.ok(embedded.html.includes(token), `Missing literal ${token}`);
  }

  assert.ok(embedded.html.includes('data-source="assets/index-abc.css"'));
  assert.ok(embedded.html.includes('data-source="assets/index-abc.js"'));
  assert.ok(embedded.html.includes('type="module"'));
  assert.doesNotMatch(embedded.html, /\.\/assets\//);
  assert.doesNotMatch(embedded.html, /\b(?:src|href)="\.\/assets\//);
  assert.doesNotMatch(embedded.html, /data:text\/javascript/i);
  assert.ok(embedded.html.includes("<\\/script>"), "JS closing-tag text must be escaped");
  assert.equal((embedded.html.match(/<script\b/g) ?? []).length, 1);
  assert.equal((embedded.html.match(/<\/script>/g) ?? []).length, 1);
  assert.match(embedded.generated, /EMBEDDED_RENDERER_SHA256/);
});

test("renderer embedding is deterministic for identical Vite output", async () => {
  const html = '<html><head><link href="./assets/style.css"></head><body><script type="module" src="./assets/app.js"></script></body></html>';
  const assets = {
    "assets/style.css": 'body::before{content:"$&"}',
    "assets/app.js": 'globalThis.example="$\'";',
  };
  const first = await embedFixture(html, assets);
  const second = await embedFixture(html, assets);

  assert.equal(first.generated, second.generated);
  assert.equal(first.html, second.html);
});
