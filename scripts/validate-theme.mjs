#!/usr/bin/env node
// Builder-side mirror of DownloadedThemeValidator (ModulaColor.swift).
// The Swift validator decides on device; this exists so a theme can be
// checked before submission. Keep the rules in step.
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";

const TOP = ["schema","id","version","themeAPI","name","summary","accent","onAccent","light","dark"];
const TOKENS = ["canvas","surface","elevated","textPrimary","textSecondary","textSecondaryHighContrast","textTertiary"];
const fail = (m) => { throw new Error(m); };
const sameKeys = (o, keys) => o && typeof o === "object" && !Array.isArray(o)
  && Object.keys(o).length === keys.length && keys.every((k) => k in o);
function hex(v, f) {
  if (typeof v !== "string" || !/^#[0-9A-Fa-f]{6}$/.test(v)) fail(`${f} is not an opaque #RRGGBB colour`);
  return v.toUpperCase();
}
function luminance(h) {
  const n = parseInt(h.slice(1), 16);
  const lin = (c) => { const s = c / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; };
  return 0.2126 * lin((n >> 16) & 255) + 0.7152 * lin((n >> 8) & 255) + 0.0722 * lin(n & 255);
}
const contrast = (a, b) => { const x = luminance(a), y = luminance(b); return (Math.max(x,y)+0.05)/(Math.min(x,y)+0.05); };
function strings(o, max, f) {
  if (!o || typeof o !== "object" || !("en-GB" in o) || Object.keys(o).some((k) => !["en-GB","ro"].includes(k))) fail(`${f} localisations`);
  for (const v of Object.values(o)) {
    if (typeof v !== "string" || !v.trim() || v.trim().length > max || /[\u0000-\u001F\u007F]/.test(v)) fail(f);
  }
}
function mode(t, dark, accent) {
  const name = dark ? "dark" : "light";
  if (!sameKeys(t, TOKENS)) fail(`${name} tokens`);
  t = Object.fromEntries(TOKENS.map((k) => [k, hex(t[k], `${name}.${k}`)]));
  const bgs = [t.canvas, t.surface, t.elevated];
  for (const b of bgs) if (dark ? luminance(b) > 0.09 : luminance(b) < 0.35) fail(`${name} background luminance`);
  if (contrast(t.canvas,t.surface) < 1.04 || contrast(t.surface,t.elevated) < 1.04) fail(`${name} surfaces are indistinguishable`);
  const floors = { textPrimary: 7, textSecondary: 4.5, textSecondaryHighContrast: 7, textTertiary: 4.5 };
  const minima = {};
  for (const [f, floor] of Object.entries(floors)) {
    minima[f] = Math.min(...bgs.map((b) => contrast(t[f], b)));
    if (minima[f] < floor) fail(`${name} ${f} contrast ${minima[f].toFixed(2)} < ${floor}`);
  }
  for (const b of bgs) if (contrast(t.textSecondaryHighContrast,b) < contrast(t.textSecondary,b)) fail(`${name} high contrast is weaker`);
  minima.accent = Math.min(...bgs.map((b) => contrast(accent, b)));
  if (minima.accent < 3) fail(`${name} accent contrast ${minima.accent.toFixed(2)} < 3`);
  // The shell keeps success/warning/danger (UIKit system colours, pinned at
  // their standard values), so a package must prove it cannot swallow them.
  // Floors are the built-in canvases' own worst cases rounded up — light
  // Paper elevated 1.81/1.79/2.89, dark Dim elevated 5.47/5.38/3.24. 3:1 in
  // light is unreachable: systemOrange is 2.20:1 on white.
  const shell = dark
    ? { success: ["#30D158", 5], warning: ["#FF9F0A", 5], danger: ["#FF453A", 3] }
    : { success: ["#34C759", 1.8], warning: ["#FF9500", 1.8], danger: ["#FF3B30", 2.9] };
  for (const [f, [colour, floor]] of Object.entries(shell)) {
    minima[f] = Math.min(...bgs.map((b) => contrast(colour, b)));
    if (minima[f] < floor) fail(`${name} shell ${f} contrast ${minima[f].toFixed(2)} < ${floor}`);
  }
  // Shell separator as drawn: black 8% in light, white 10% in dark.
  const composite = (bg) => {
    const n = parseInt(bg.slice(1), 16), ink = dark ? 255 : 0, a = dark ? 0.10 : 0.08;
    return "#" + [16, 8, 0].map((s) => Math.round(ink * a + ((n >> s) & 255) * (1 - a))
      .toString(16).padStart(2, "0")).join("").toUpperCase();
  };
  minima.separator = Math.min(...bgs.map((b) => contrast(composite(b), b)));
  if (minima.separator < 1.15) fail(`${name} shell separator contrast ${minima.separator.toFixed(2)} < 1.15`);
  return minima;
}
let failed = false;
for (const path of process.argv.slice(2)) {
  try {
    const data = readFileSync(path);
    if (!data.length || data.length > 64 * 1024) fail("package size");
    const t = JSON.parse(data);
    if (!sameKeys(t, TOP)) fail("unknown or missing fields");
    if (t.schema !== "modula.theme.1") fail("schema");
    if (t.themeAPI !== 1) fail("theme API");
    if (!/^[a-z0-9.-]{3,128}$/.test(t.id) || !t.id.includes(".") || t.id.startsWith(".") || t.id.endsWith(".") || t.id.includes("..")) fail("id");
    if (!/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/.test(t.version)) fail("version");
    strings(t.name, 60, "name"); strings(t.summary, 200, "summary");
    const accent = hex(t.accent, "accent"), onAccent = hex(t.onAccent, "onAccent");
    const light = mode(t.light, false, accent), dark = mode(t.dark, true, accent);
    if (contrast(onAccent, accent) < 4.5) fail("onAccent contrast");
    const r = (o) => Object.entries(o).map(([k,v]) => `${k} ${v.toFixed(2)}`).join(", ");
    console.log(`OK ${path} ${t.id} ${t.version} sha256=${createHash("sha256").update(data).digest("hex")}`);
    console.log(`   light minima: ${r(light)} | dark minima: ${r(dark)} | onAccent ${contrast(onAccent,accent).toFixed(2)}`);
  } catch (e) { failed = true; console.error(`FAIL ${path}: ${e.message}`); }
}
if (process.argv.length < 3) { console.error("usage: validate-theme.mjs <theme.json>..."); failed = true; }
process.exit(failed ? 1 : 0);
