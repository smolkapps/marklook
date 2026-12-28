#!/usr/bin/env bash
# Reproducible local performance and footprint benchmark for MarkLook.
# Measures end-to-end CLI render latency (process startup + Markdown -> HTML + MathML)
# and prints bundle/binary sizes.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RUNS="${BENCH_RUNS:-10}"
WARMUP="${BENCH_WARMUP:-1}"

find_marklook_cli() {
  for cand in \
    "${MARKLOOK_CLI:-}" \
    "${MARKLOOK_BUILD_DIR:-$ROOT_DIR/build}/MarkLook.app/Contents/Resources/marklook-cli" \
    "$ROOT_DIR/build/MarkLook.app/Contents/Resources/marklook-cli" \
    "/Applications/MarkLook.app/Contents/Resources/marklook-cli" \
    "$ROOT_DIR/core/target/release/marklook-cli"; do
    if [[ -n "$cand" && -x "$cand" ]]; then
      echo "$cand"
      return 0
    fi
  done
  return 1
}

MARKLOOK_BIN="$(find_marklook_cli || true)"
if [[ -z "$MARKLOOK_BIN" ]]; then
  echo "ERROR: marklook-cli not found. Run ./macos/build.sh or set MARKLOOK_CLI=/path/to/marklook-cli" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/marklook-bench.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/small.md" <<'MD'
# Hello MarkLook

Quick **test**.
MD

cat > "$TMP_DIR/feature.md" <<'MD'
---
title: Release Verification
author: Engineering Team
tags:
  - obsidian
  - rust
  - macos
status: Released
---

# Release Verification

See [[Architecture]] and [[Benchmarks|Performance Notes]] with ==highlighted== terms and #obsidian #project/marklook.

> [!NOTE]
> Native Rust Markdown engine with strict HTML sanitization and zero JavaScript.
>
> > [!TIP]
> > Nested callouts and inline math $E = mc^2$ compile offline to HTML5 MathML.

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

- [x] GFM tables and task lists
- [x] Native syntax highlighting
- [ ] Zero JavaScript runtime

```rust
pub fn render(input: &str) -> String {
    let items = vec!["md", "mdx", "mdc"];
    format!("count={}", items.len() + input.len())
}
```

| Extension | Content Type | Engine |
|---|---|---|
| `.md` | `net.daringfireball.markdown` | Rust `pulldown-cmark` |
| `.mdx` | `org.smolkin.marklook.mdx` | Rust + Swift |
MD

python3 - "$TMP_DIR/large-100kb.md" 400 <<'PY'
import sys
out, blocks = sys.argv[1], int(sys.argv[2])
chunks = ["# Large Technical Specification\n\n"]
for i in range(blocks):
    chunks.append(
        f"## Section {i}\n\n"
        f"Reference [[Spec {i}]] with ==note {i}== and #bench/tag{i % 7}.\n\n"
        "```rust\n"
        f"pub fn step_{i}(x: i64) -> i64 {{\n"
        f"    let v = x.wrapping_mul({i + 3});\n"
        "    v ^ 0x55aa\n"
        "}\n"
        "```\n\n"
    )
with open(out, "w", encoding="utf-8") as f:
    f.write("".join(chunks))
PY

python3 - "$TMP_DIR/xlarge-200kb.md" 800 <<'PY'
import sys
out, blocks = sys.argv[1], int(sys.argv[2])
chunks = ["# Extra-Large Technical Specification\n\n"]
for i in range(blocks):
    chunks.append(
        f"## Section {i}\n\n"
        f"Reference [[Spec {i}]] with ==note {i}== and #bench/tag{i % 7}.\n\n"
        "```swift\n"
        f"func step_{i}(_ x: Int) -> Int {{\n"
        f"    return (x &* {i + 7}) ^ 0x55aa\n"
        "}\n"
        "```\n\n"
    )
with open(out, "w", encoding="utf-8") as f:
    f.write("".join(chunks))
PY

python3 - "$MARKLOOK_BIN" "$RUNS" "$WARMUP" "$TMP_DIR" <<'PY'
import os, platform, statistics, subprocess, sys, time

ml_cli, runs_s, warmup_s, tmp_dir = sys.argv[1:5]
runs = int(runs_s)
warmup = int(warmup_s)

fixtures = [
    ("Small note", os.path.join(tmp_dir, "small.md")),
    ("Feature probe (frontmatter, callouts, math, code)", os.path.join(tmp_dir, "feature.md")),
    ("Large spec (400 code blocks)", os.path.join(tmp_dir, "large-100kb.md")),
    ("Extra-large spec (800 code blocks)", os.path.join(tmp_dir, "xlarge-200kb.md")),
]

def bench(cmd):
    for _ in range(warmup):
        r = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if r.returncode != 0:
            raise RuntimeError(f"Command failed ({r.returncode}): {cmd}")
    times = []
    for _ in range(runs):
        t0 = time.perf_counter()
        r = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        t1 = time.perf_counter()
        if r.returncode != 0:
            raise RuntimeError(f"Command failed ({r.returncode}): {cmd}")
        times.append((t1 - t0) * 1000.0)
    return statistics.median(times), min(times), max(times)

def sw_vers():
    try:
        return subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip()
    except Exception:
        return platform.mac_ver()[0]

def cpu_brand():
    try:
        return subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    except Exception:
        return platform.machine()

ml_ver = subprocess.check_output([ml_cli, "--version"], text=True).strip()
ml_size = os.path.getsize(ml_cli)

print(f"Environment: macOS {sw_vers()} | {cpu_brand()} ({platform.machine()}) | runs={runs}, warmup={warmup}")
print(f"MarkLook CLI: {ml_cli} ({ml_ver}, {ml_size:,} bytes)")
print()
print("| Workload | Bytes | Median | Min | Throughput |")
print("|---|---:|---:|---:|---:|")

for label, path in fixtures:
    sz = os.path.getsize(path)
    med, mn, _ = bench([ml_cli, path])
    tp = f"{(sz / (1024 * 1024)) / (med / 1000.0):.1f} MiB/s" if sz >= 4096 else "—"
    print(f"| {label} | {sz:,} | {med:.1f} ms | {mn:.1f} ms | {tp} |")

app_bundle = os.path.abspath(os.path.join(os.path.dirname(ml_cli), "..", ".."))
if app_bundle.endswith(".app") and os.path.isdir(app_bundle):
    def du_kb(p):
        out = subprocess.check_output(["du", "-sk", p], text=True).split()[0]
        return int(out)
    print()
    print(f"App bundle on disk: {du_kb(app_bundle):,} KB ({du_kb(app_bundle)/1024:.1f} MiB)")
    for rel, name in [
        ("Contents/PlugIns/MarkLookPreview.appex", "Preview extension"),
        ("Contents/PlugIns/MarkLookThumbnail.appex", "Thumbnail extension"),
    ]:
        p = os.path.join(app_bundle, rel)
        if os.path.isdir(p):
            print(f"  {name}: {du_kb(p):,} KB ({du_kb(p)/1024:.2f} MiB)")
PY
