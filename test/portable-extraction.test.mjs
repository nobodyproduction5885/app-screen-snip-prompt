import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const packagePath = new URL("../package.json", import.meta.url);
const lockPath = new URL("../package-lock.json", import.meta.url);
const builderPath = new URL("../node_modules/app-builder-lib/package.json", import.meta.url);
const nsisTargetPath = new URL(
  "../node_modules/app-builder-lib/out/targets/nsis/NsisTarget.js",
  import.meta.url,
);

test("portable launches isolate extracted resources with pinned builder 26.15.3", async () => {
  const [pkg, lock, builder, implementation] = await Promise.all([
    readFile(packagePath, "utf8").then(JSON.parse),
    readFile(lockPath, "utf8").then(JSON.parse),
    readFile(builderPath, "utf8").then(JSON.parse),
    readFile(nsisTargetPath, "utf8"),
  ]);

  assert.equal(pkg.build.win.target[0].target, "portable");
  assert.equal(pkg.build.asar, false);
  assert.equal(lock.packages["node_modules/app-builder-lib"].version, "26.15.3");
  assert.equal(builder.version, "26.15.3");

  // The pinned implementation differs from the v26 PortableOptions docs.
  // false -> defines.UNPACK_DIR_NAME = generateKsuid(), shared per build.
  // true  -> omits UNPACK_DIR_NAME, NSIS uses per-launch $PLUGINSDIR/app.
  assert.match(
    implementation,
    /typeof unpackDirName === ["']string["']\s*\|\|\s*!unpackDirName/,
    "Pinned NSIS source changed: re-review the option's actual semantics.",
  );
  assert.equal(
    pkg.build.portable?.unpackDirName,
    true,
    "app-builder-lib 26.15.3 requires true for launch-isolated NSIS extraction.",
  );
});
