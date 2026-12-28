#!/usr/bin/env node
/**
 * Build & 16-locale static site generator + validator for https://smolkapps.com/marklook/.
 *
 * Usage:
 *   node scripts/build-site.mjs extract  -> site-i18n/segments.json
 *   node scripts/build-site.mjs apply    -> dist-site/ (+ strict build-time validation)
 */
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const require = createRequire(import.meta.url);
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

function loadHtmlParser() {
  const localMod = path.resolve(__dirname, "../site-i18n/node_modules/node-html-parser");
  if (fs.existsSync(localMod)) return require(localMod);
  const homeDir = process.env.HOME || "";
  const fallbacks = [
    path.join(homeDir, "Documents/projects/smolkapps.com-hub/package.json"),
    path.join(homeDir, "Documents/projects/2026/flowspeak/scripts/i18n/package.json"),
  ];
  for (const pkg of fallbacks) {
    if (fs.existsSync(pkg)) return createRequire(pkg)("node-html-parser");
  }
  return require("node-html-parser");
}
const { parse } = loadHtmlParser();

const REPO_ROOT = path.resolve(__dirname, "..");
const SRC_DIR = path.join(REPO_ROOT, "site");
const OUT_DIR = path.join(REPO_ROOT, "dist-site");
const I18N_DIR = path.join(REPO_ROOT, "site-i18n");

const cfg = JSON.parse(fs.readFileSync(path.join(I18N_DIR, "locales.json"), "utf8"));
const BASE_PATH = (cfg.basePath || "/marklook").replace(/\/$/, "");
const ORIGIN = (cfg.origin || "https://smolkapps.com").replace(/\/$/, "");
const LOCALES = cfg.locales;
const ACTIVE = cfg.active.filter((c) => c !== "en");
const byCode = (c) => LOCALES.find((l) => l.code === c);

const BLOCK = "p,h1,h2,h3,h4,h5,h6,li,blockquote,figcaption,summary,dt,dd,caption,th,td,button";
const EXTRA = [
  "a.skip",
  "a.button",
  ".nav-links a",
  ".foot-links a",
  ".foot > span",
  ".notice",
];
const SKIP_TAGS = new Set(["SCRIPT", "STYLE", "PRE", "CODE", "SVG"]);
const ASSET_EXT = /\.(svg|png|jpe?g|webp|avif|ico|xml|json|txt|webmanifest|css|js|woff2?|pdf|map|dmg|gz|zip|mp4|gif)$/i;
const SHARED_PREFIX = ["/api/", `${BASE_PATH}/downloads/`, `${BASE_PATH}/assets/`];

const sha = (s) => crypto.createHash("sha1").update(s).digest("hex").slice(0, 16);
const norm = (s) => (s || "").replace(/\s+/g, " ").trim();
const hasLetters = (s) => /[A-Za-z]/.test(s);

function walkFiles(dir, out = []) {
  for (const e of fs.readdirSync(dir)) {
    if (LOCALES.some((l) => l.code !== "en" && e === l.code)) continue;
    if (e === "og-card.html") continue;
    const p = path.join(dir, e);
    const st = fs.statSync(p);
    if (st.isDirectory()) walkFiles(p, out);
    else out.push(p);
  }
  return out;
}

function insideSkip(el) {
  let cur = el;
  while (cur) {
    if (cur.tagName && SKIP_TAGS.has(cur.tagName)) return true;
    if (cur.getAttribute && cur.getAttribute("data-no-i18n") != null) return true;
    cur = cur.parentNode;
  }
  return false;
}

function targets(root) {
  const set = new Set();
  root.querySelectorAll(BLOCK).forEach((e) => set.add(e));
  EXTRA.forEach((sel) => root.querySelectorAll(sel).forEach((e) => set.add(e)));
  return [...set].filter((e) => {
    if (insideSkip(e)) return false;
    for (const c of e.querySelectorAll("*")) {
      if (set.has(c)) return false;
    }
    const t = norm(e.text);
    return t.length > 0 && hasLetters(t);
  });
}

const ATTRS = [
  ['meta[name="description"]', "content"],
  ['meta[property="og:title"]', "content"],
  ['meta[property="og:description"]', "content"],
  ['meta[property="og:image:alt"]', "content"],
  ['meta[name="twitter:title"]', "content"],
  ['meta[name="twitter:description"]', "content"],
  ['meta[name="twitter:image:alt"]', "content"],
  ["img[alt]", "alt"],
  ["[aria-label]", "aria-label"],
  ["[data-copied]", "data-copied"],
  ["[data-shared-msg]", "data-shared-msg"],
  ["[data-copied-msg]", "data-copied-msg"],
];

function eachSegment(html, cb) {
  const root = parse(html, { comment: false });
  for (const el of targets(root)) {
    cb("html", el.innerHTML, (v) => { el.innerHTML = v; }, el);
  }
  const titleEl = root.querySelector("title");
  if (titleEl && hasLetters(titleEl.text)) {
    cb("text", titleEl.text, (v) => { titleEl.set_content(v); }, titleEl);
  }
  for (const [sel, attr] of ATTRS) {
    for (const el of root.querySelectorAll(sel)) {
      if (insideSkip(el)) continue;
      const v = el.getAttribute(attr);
      if (v && hasLetters(v) && norm(v)) {
        cb("attr", v, (nv) => el.setAttribute(attr, nv), el);
      }
    }
  }
  return root;
}

function pageSubpathFromRel(rel) {
  const unix = rel.split(path.sep).join("/");
  if (unix === "index.html") return "/";
  if (unix.endsWith("/index.html")) return "/" + unix.slice(0, -"index.html".length);
  return "/" + unix;
}

function localeHref(code, subPath) {
  if (code === "en") return `${BASE_PATH}${subPath}`;
  return `${BASE_PATH}/${code}${subPath}`;
}

const GLOBE_SVG = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/></svg>`;

function buildLangSwitcher(currentCode, subPath) {
  const cur = byCode(currentCode) || LOCALES[0];
  const links = LOCALES.map((loc) => {
    const href = localeHref(loc.code, subPath);
    const active = loc.code === currentCode ? ' aria-current="page"' : "";
    return `<a href="${href}" hreflang="${loc.code}"${active}><span>${loc.name}</span><span>${loc.short}</span></a>`;
  }).join("");
  return `<details class="lang-switch" data-no-i18n><summary aria-label="Language (${cur.name})">${GLOBE_SVG} ${cur.short}</summary><div class="lang-menu">${links}</div></details>`;
}

function injectHeadAndSwitcher(root, code, rel) {
  const subPath = pageSubpathFromRel(rel);
  const robots = root.querySelector('meta[name="robots"]')?.getAttribute("content") || "";
  const isIndexable = !robots.toLowerCase().includes("noindex");

  const head = root.querySelector("head");
  if (head && isIndexable) {
    head.querySelectorAll('link[rel="alternate"][hreflang]').forEach((n) => n.remove());
    const altHtml = [
      ...LOCALES.map((loc) => `<link rel="alternate" hreflang="${loc.code}" href="${ORIGIN}${localeHref(loc.code, subPath)}" />`),
      `<link rel="alternate" hreflang="x-default" href="${ORIGIN}${localeHref("en", subPath)}" />`,
    ].join("\n  ");
    head.insertAdjacentHTML("beforeend", "\n  " + altHtml + "\n");
  }

  const nav = root.querySelector(".nav-links");
  if (nav) {
    nav.querySelectorAll(".lang-switch").forEach((n) => n.remove());
    nav.insertAdjacentHTML("beforeend", buildLangSwitcher(code, subPath));
  }
}

function rewriteInternalLinks(root, code) {
  const hasLocalizedLlms = fs.existsSync(path.join(I18N_DIR, "llms", `${code}.txt`));
  for (const el of root.querySelectorAll("a[href], link[href]")) {
    if (el.getAttribute("data-no-i18n") != null) continue;
    if (el.parentNode && insideSkip(el)) continue;
    if (el.getAttribute("rel") === "alternate") continue;
    const v = el.getAttribute("href");
    if (!v || !v.startsWith("/") || v.startsWith("//")) continue;
    if (SHARED_PREFIX.some((p) => v.startsWith(p))) continue;
    if (hasLocalizedLlms && v === `${BASE_PATH}/llms.txt`) {
      el.setAttribute("href", `${BASE_PATH}/${code}/llms.txt`);
      continue;
    }
    const pathOnly = v.split(/[?#]/)[0];
    const last = pathOnly.split("/").pop();
    if (ASSET_EXT.test(last) || last.includes(".")) continue;
    if (v === BASE_PATH || v === `${BASE_PATH}/`) {
      el.setAttribute("href", `${BASE_PATH}/${code}/`);
    } else if (v.startsWith(`${BASE_PATH}/`)) {
      el.setAttribute("href", `${BASE_PATH}/${code}${v.slice(BASE_PATH.length)}`);
    }
  }
}

function toLocaleUrl(rawUrl, code) {
  try {
    const u = new URL(rawUrl);
    if (u.pathname === BASE_PATH || u.pathname === `${BASE_PATH}/`) {
      u.pathname = `${BASE_PATH}/${code}/`;
    } else if (u.pathname.startsWith(`${BASE_PATH}/`)) {
      u.pathname = `${BASE_PATH}/${code}${u.pathname.slice(BASE_PATH.length)}`;
    }
    return u.href;
  } catch {
    return rawUrl;
  }
}

function validateLocaleCaches() {
  const segPath = path.join(I18N_DIR, "segments.json");
  if (!fs.existsSync(segPath)) return [];
  const segs = JSON.parse(fs.readFileSync(segPath, "utf8"));
  const errs = [];
  const hasTag = (s) => /<[a-zA-Z]/.test(s);
  const extractAttrs = (s) => [...s.matchAll(/\b(id|href)="([^"]*)"/g)].map((m) => `${m[1]}=${m[2]}`).sort().join("|");
  for (const code of ACTIVE) {
    const cachePath = path.join(I18N_DIR, "cache", `${code}.json`);
    if (!fs.existsSync(cachePath)) {
      errs.push(`i18n ${code}: missing cache file ${cachePath}`);
      continue;
    }
    const cache = JSON.parse(fs.readFileSync(cachePath, "utf8"));
    for (const [k, en] of Object.entries(segs)) {
      if (!(k in cache)) continue;
      const tr = String(cache[k]);
      if (hasTag(en) !== hasTag(tr)) {
        errs.push(`i18n ${code}[${k}]: HTML tag presence mismatch (EN=${hasTag(en)} TR=${hasTag(tr)})`);
      }
      const enAttrs = extractAttrs(en);
      const trAttrs = extractAttrs(tr);
      if (enAttrs !== trAttrs) {
        errs.push(`i18n ${code}[${k}]: id/href attr mismatch (EN=${enAttrs} TR=${trAttrs})`);
      }
    }
  }
  return errs;
}

function validateBuild(outHtmlFiles, totalMissing) {
  const errs = [...validateLocaleCaches()];
  const cssPath = path.join(OUT_DIR, "assets", "styles.css");
  if (!fs.existsSync(cssPath) || !fs.readFileSync(cssPath, "utf8").includes("prefers-color-scheme: dark")) {
    errs.push("CSS missing @media (prefers-color-scheme: dark) block");
  }
  for (const reqFile of ["favicon.svg", "site.webmanifest", "llms.txt", "sitemap.xml", "404.html", "assets/apple-touch-icon.png", "assets/icon-192.png", "assets/icon-512.png", "assets/og-marklook.png"]) {
    if (!fs.existsSync(path.join(OUT_DIR, reqFile))) {
      errs.push(`Missing required asset: ${reqFile}`);
    }
  }
  for (const file of outHtmlFiles) {
    const raw = fs.readFileSync(file, "utf8");
    const rel = path.relative(OUT_DIR, file);
    if ((raw.match(/<!doctype\s+html>/gi) || []).length !== 1) {
      errs.push(`${rel}: expected exactly 1 <!doctype html> declaration`);
    }
    const root = parse(raw, { comment: false });
    const html = root.querySelector("html");
    const lang = html?.getAttribute("lang") || "";
    const dir = html?.getAttribute("dir") || "";
    if ((lang === "ar" || lang === "he") && dir !== "rtl") {
      errs.push(`${rel}: expected dir="rtl" for ${lang}`);
    }
    for (const img of root.querySelectorAll("img")) {
      const src = (img.getAttribute("src") || "").split(/[?#]/)[0];
      const alt = img.getAttribute("alt") || "";
      if (!alt.trim()) errs.push(`${rel}: empty img alt for ${src}`);
      if (!img.getAttribute("width") || !img.getAttribute("height")) {
        errs.push(`${rel}: missing width/height on ${src}`);
      }
      if (src.startsWith(`${BASE_PATH}/`)) {
        const localAsset = path.join(OUT_DIR, src.slice(BASE_PATH.length + 1));
        if (!fs.existsSync(localAsset)) {
          errs.push(`${rel}: missing image asset ${src} -> ${localAsset}`);
        }
      }
    }
    for (const linkEl of root.querySelectorAll("a[href], link[href]")) {
      const href = (linkEl.getAttribute("href") || "").split(/[?#]/)[0];
      if (!href.startsWith(`${BASE_PATH}/`)) continue;
      if (href.startsWith(`${BASE_PATH}/downloads/`)) continue;
      const tail = href.slice(BASE_PATH.length + 1);
      if (!tail) continue;
      const candidate = tail.endsWith("/")
        ? path.join(OUT_DIR, tail, "index.html")
        : path.join(OUT_DIR, tail);
      if (!fs.existsSync(candidate) && !fs.existsSync(path.join(OUT_DIR, tail, "index.html"))) {
        errs.push(`${rel}: broken internal link ${href}`);
      }
    }
  }
  if (process.env.ALLOW_MISSING !== "1" && totalMissing > 0) {
    errs.push(`Unlocalized fallback segments remain: totalMissing=${totalMissing}`);
  }
  if (errs.length > 0) {
    console.error("Validation errors:\n" + errs.join("\n"));
    process.exit(1);
  }
  console.log(`validated ${outHtmlFiles.length} output HTML pages: 0 broken links, 0 missing assets, dark-mode CSS, RTL, alt & i18n checks OK`);
}

const serializeHtml = (root) => "<!doctype html>\n" + root.toString().replace(/^\s*<!doctype\s+html>\s*/i, "");

const cmd = process.argv[2];

if (cmd === "extract") {
  const segs = {};
  const htmlFiles = walkFiles(SRC_DIR).filter((f) => f.endsWith(".html"));
  for (const f of htmlFiles) {
    eachSegment(fs.readFileSync(f, "utf8"), (kind, val) => {
      const v = kind === "html" ? val.trim() : norm(val);
      if (v) segs[sha(v)] = v;
    });
  }
  fs.mkdirSync(I18N_DIR, { recursive: true });
  const outPath = path.join(I18N_DIR, "segments.json");
  fs.writeFileSync(outPath, JSON.stringify(segs, null, 2) + "\n");
  console.log(`extracted ${Object.keys(segs).length} unique segments across ${htmlFiles.length} HTML files -> ${outPath}`);
  process.exit(0);
}

if (cmd === "apply") {
  fs.rmSync(OUT_DIR, { recursive: true, force: true });
  fs.mkdirSync(OUT_DIR, { recursive: true });

  const allFiles = walkFiles(SRC_DIR);
  const srcHtmlFiles = [];
  const outHtmlFiles = [];
  for (const f of allFiles) {
    const rel = path.relative(SRC_DIR, f);
    const dst = path.join(OUT_DIR, rel);
    fs.mkdirSync(path.dirname(dst), { recursive: true });
    if (f.endsWith(".html")) {
      srcHtmlFiles.push(f);
      const root = parse(fs.readFileSync(f, "utf8"), { comment: false });
      const htmlEl = root.querySelector("html");
      if (htmlEl) {
        htmlEl.setAttribute("lang", "en");
        htmlEl.setAttribute("dir", "ltr");
      }
      injectHeadAndSwitcher(root, "en", rel);
      fs.writeFileSync(dst, serializeHtml(root));
      outHtmlFiles.push(dst);
    } else {
      fs.copyFileSync(f, dst);
    }
  }
  console.log(`  en: ${srcHtmlFiles.length} pages built`);

  let totalMissing = 0;
  for (const code of ACTIVE) {
    const loc = byCode(code);
    const cachePath = path.join(I18N_DIR, "cache", `${code}.json`);
    const cache = fs.existsSync(cachePath) ? JSON.parse(fs.readFileSync(cachePath, "utf8")) : {};
    let pages = 0, hit = 0, miss = 0;

    for (const f of srcHtmlFiles) {
      const rel = path.relative(SRC_DIR, f);
      const root = eachSegment(fs.readFileSync(f, "utf8"), (kind, val, setv) => {
        const v = kind === "html" ? val.trim() : norm(val);
        if (!v) return;
        const t = cache[sha(v)];
        if (t != null) {
          setv(t);
          hit++;
        } else {
          miss++;
        }
      });

      const htmlEl = root.querySelector("html");
      if (htmlEl) {
        htmlEl.setAttribute("lang", code);
        htmlEl.setAttribute("dir", loc.dir);
      }

      rewriteInternalLinks(root, code);

      const can = root.querySelector('link[rel="canonical"]');
      if (can) can.setAttribute("href", toLocaleUrl(can.getAttribute("href"), code));

      const ogu = root.querySelector('meta[property="og:url"]');
      if (ogu) ogu.setAttribute("content", toLocaleUrl(ogu.getAttribute("content"), code));

      const ogl = root.querySelector('meta[property="og:locale"]');
      if (ogl) ogl.setAttribute("content", loc.og || code.replace("-", "_"));

      injectHeadAndSwitcher(root, code, rel);

      if (rel.replaceAll("\\", "/").endsWith("privacy/index.html")) {
        const main = root.querySelector("main");
        if (main) {
          main.insertAdjacentHTML(
            "afterbegin",
            `<p class="notice" data-no-i18n>This translation is provided for your convenience. In the event of any discrepancy, the <a href="${BASE_PATH}/privacy/">English version</a> governs.</p>`
          );
        }
      }

      const outPath = path.join(OUT_DIR, code, rel);
      fs.mkdirSync(path.dirname(outPath), { recursive: true });
      fs.writeFileSync(outPath, serializeHtml(root));
      outHtmlFiles.push(outPath);
      pages++;
    }
    const llmsSrc = path.join(I18N_DIR, "llms", `${code}.txt`);
    if (fs.existsSync(llmsSrc)) {
      fs.copyFileSync(llmsSrc, path.join(OUT_DIR, code, "llms.txt"));
    }
    totalMissing += miss;
    console.log(`  ${code}: ${pages} pages - ${hit} translated, ${miss} fallback (${Object.keys(cache).length} cached)`);
  }

  const indexableRels = srcHtmlFiles.filter((f) => !fs.readFileSync(f, "utf8").includes('name="robots" content="noindex'));
  const urlLines = [];
  for (const f of indexableRels) {
    const rel = path.relative(SRC_DIR, f);
    const subPath = pageSubpathFromRel(rel);
    const alternates = LOCALES.map((loc) =>
      `    <xhtml:link rel="alternate" hreflang="${loc.code}" href="${ORIGIN}${localeHref(loc.code, subPath)}"/>`
    ).concat([`    <xhtml:link rel="alternate" hreflang="x-default" href="${ORIGIN}${localeHref("en", subPath)}"/>`]).join("\n");
    for (const loc of LOCALES) {
      urlLines.push(`  <url>\n    <loc>${ORIGIN}${localeHref(loc.code, subPath)}</loc>\n${alternates}\n  </url>`);
    }
  }
  urlLines.push(`  <url>\n    <loc>${ORIGIN}${BASE_PATH}/llms.txt</loc>\n    <lastmod>${new Date().toISOString().slice(0, 10)}</lastmod>\n  </url>`);
  for (const code of ACTIVE) {
    if (fs.existsSync(path.join(OUT_DIR, code, "llms.txt"))) {
      urlLines.push(`  <url>\n    <loc>${ORIGIN}${BASE_PATH}/${code}/llms.txt</loc>\n    <lastmod>${new Date().toISOString().slice(0, 10)}</lastmod>\n  </url>`);
    }
  }
  const sitemapXml = `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n${urlLines.join("\n")}\n</urlset>\n`;
  fs.writeFileSync(path.join(OUT_DIR, "sitemap.xml"), sitemapXml);
  console.log(`wrote dist-site/sitemap.xml (${urlLines.length} URLs), totalMissing=${totalMissing}`);
  validateBuild(outHtmlFiles, totalMissing);
  process.exit(0);
}

console.error("Usage: node scripts/build-site.mjs <extract|apply>");
process.exit(1);
