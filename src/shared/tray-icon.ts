import { PNG } from "pngjs";

// Deterministic product-owned visual asset. No disk, renderer or Electron dependency.
export function trayIconPng(): Buffer {
  const size = 32;
  const png = new PNG({ width: size, height: size });
  for (let y = 0; y < size; y += 1) {
    for (let x = 0; x < size; x += 1) {
      const pixel = (y * size + x) * 4;
      const inside = x >= 3 && x <= 28 && y >= 3 && y <= 28;
      const corner =
        ((x >= 7 && x <= 14) && (y === 7 || y === 8)) ||
        ((y >= 7 && y <= 14) && (x === 7 || x === 8)) ||
        ((x >= 17 && x <= 24) && (y === 23 || y === 24)) ||
        ((y >= 17 && y <= 24) && (x === 23 || x === 24));
      png.data[pixel] = corner ? 255 : 31;
      png.data[pixel + 1] = corner ? 255 : 111;
      png.data[pixel + 2] = corner ? 255 : 190;
      png.data[pixel + 3] = inside ? 255 : 0;
    }
  }
  return PNG.sync.write(png);
}
