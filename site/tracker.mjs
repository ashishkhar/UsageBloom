// Usage Bloom — first-party download & visit log, plus a password-protected /stats dashboard.
// Everything stays on this server as JSON lines in DATA_DIR (outside the web root). No third parties.
import { appendFile, mkdir, readFile } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { timingSafeEqual } from "node:crypto";

const DATA_DIR = process.env.DATA_DIR || fileURLToPath(new URL("../usage_bloom_data/", import.meta.url));
const DOWNLOADS = join(DATA_DIR, "downloads.jsonl");
const VISITS = join(DATA_DIR, "visits.jsonl");
const USER = process.env.STATS_USER || "",
  PASS = process.env.STATS_PASS || "";
// Local checkouts are untracked unless a private dashboard is configured.
const enabled = Boolean(USER && PASS);
if (enabled) await mkdir(DATA_DIR, { recursive: true, mode: 0o700 });

function clientIP(req) {
  const cf = req.headers["cf-connecting-ip"];
  if (cf) return String(cf).trim();
  const xff = req.headers["x-forwarded-for"];
  if (xff) return String(xff).split(",")[0].trim();
  return req.socket.remoteAddress || "";
}

function parseUA(ua = "") {
  const os = /iPhone|iPad/.test(ua)
    ? "iOS"
    : /Android/.test(ua)
      ? "Android"
      : /Mac OS X|Macintosh/.test(ua)
        ? "macOS"
        : /Windows/.test(ua)
          ? "Windows"
          : /Linux/.test(ua)
            ? "Linux"
            : "Other";
  const browser = /Edg\//.test(ua)
    ? "Edge"
    : /OPR\//.test(ua)
      ? "Opera"
      : /Firefox\//.test(ua)
        ? "Firefox"
        : /Chrome\//.test(ua)
          ? "Chrome"
          : /Safari\//.test(ua)
            ? "Safari"
            : /curl|wget|python|Go-http|node/i.test(ua)
              ? "Script"
              : "Other";
  const arch = /Intel Mac OS X/.test(ua) ? "Mac (Intel/AS — browsers report Intel)" : "";
  const bot = /bot|crawl|spider|slurp|facebookexternalhit|preview|monitor|uptime|headless/i.test(ua);
  return { os, browser, arch, bot };
}

function record(req, extra) {
  const ua = req.headers["user-agent"] || "";
  return {
    ts: new Date().toISOString(),
    ip: clientIP(req),
    country: req.headers["cf-ipcountry"] || "",
    city: req.headers["cf-ipcity"] || "",
    ua,
    ...parseUA(ua),
    referer: req.headers["referer"] || "",
    lang: String(req.headers["accept-language"] || "").split(",")[0],
    ray: req.headers["cf-ray"] || "",
    ...extra,
  };
}

const write = (file, obj) =>
  appendFile(file, JSON.stringify(obj) + "\n", { mode: 0o600 }).catch((e) =>
    console.error("tracker:", e.message),
  );

/** Log a download once per actual fetch (not HEAD, not later byte-range chunks). */
export function trackDownload(req, path, status, range) {
  if (!enabled || req.method !== "GET" || (status !== 200 && status !== 206)) return;
  if (range && range.start > 0) return;
  write(DOWNLOADS, record(req, { file: path.split("/").pop(), status }));
}

/** Log a page view of the landing page. */
export function trackVisit(req, path) {
  if (!enabled || req.method !== "GET") return;
  const url = new URL(req.url, "http://x");
  write(
    VISITS,
    record(req, { path, utm: url.searchParams.get("utm_source") || url.searchParams.get("ref") || "" }),
  );
}

async function readLines(file) {
  try {
    return (await readFile(file, "utf8"))
      .split("\n")
      .filter(Boolean)
      .map((l) => {
        try {
          return JSON.parse(l);
        } catch {
          return null;
        }
      })
      .filter(Boolean);
  } catch {
    return [];
  }
}

function authorized(req) {
  if (!enabled) return false;
  const m = /^Basic (.+)$/.exec(req.headers.authorization || "");
  if (!m) return false;
  const given = Buffer.from(Buffer.from(m[1], "base64").toString("utf8"));
  const want = Buffer.from(`${USER}:${PASS}`);
  return given.length === want.length && timingSafeEqual(given, want);
}

const esc = (s) =>
  String(s ?? "").replace(
    /[&<>"']/g,
    (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c],
  );
// Spreadsheet apps can treat untrusted text starting with a formula as executable.
function csvValue(value) {
  const text = String(value ?? "").replace(/"/g, '""');
  return /^\s*[=@+\-]/.test(text) ? "'" + text : text;
}

function tally(rows, key) {
  const m = new Map();
  for (const r of rows) {
    const k = (typeof key === "function" ? key(r) : r[key]) || "—";
    m.set(k, (m.get(k) || 0) + 1);
  }
  return [...m.entries()].sort((a, b) => b[1] - a[1]);
}

/** Handles /stats, /stats.json and /stats/downloads.csv. Returns true if it answered. */
export async function handleStats(req, res, path) {
  if (!/^\/stats(\.json|\/downloads\.csv|\/visits\.csv)?\/?$/.test(path)) return false;
  if (!enabled) return false; // dashboard disabled → falls through to 404
  const base = {
    "Cache-Control": "no-store",
    "X-Robots-Tag": "noindex, nofollow",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
  };
  if (!authorized(req)) {
    res.writeHead(401, {
      ...base,
      "WWW-Authenticate": 'Basic realm="Usage Bloom stats", charset="UTF-8"',
      "Content-Type": "text/plain",
    });
    res.end("Authentication required");
    return true;
  }
  path = path.replace(/\/$/, "");
  const [downloads, visits] = await Promise.all([readLines(DOWNLOADS), readLines(VISITS)]);
  const humanD = downloads.filter((d) => !d.bot),
    humanV = visits.filter((v) => !v.bot);

  if (path.endsWith(".csv")) {
    const rows = path.includes("downloads") ? downloads : visits;
    const cols = [
      "ts",
      "ip",
      "country",
      "city",
      "file",
      "path",
      "os",
      "browser",
      "bot",
      "referer",
      "lang",
      "utm",
      "ua",
      "ray",
    ];
    const csv = [cols.join(",")]
      .concat(rows.map((r) => cols.map((c) => `"${csvValue(r[c])}"`).join(",")))
      .join("\n");
    res.writeHead(200, {
      ...base,
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": `attachment; filename="${path.split("/").pop()}"`,
    });
    res.end(csv);
    return true;
  }
  const summary = {
    downloads: downloads.length,
    downloadsHuman: humanD.length,
    uniqueDownloaders: new Set(humanD.map((d) => d.ip)).size,
    visits: visits.length,
    visitsHuman: humanV.length,
    uniqueVisitors: new Set(humanV.map((v) => v.ip)).size,
  };
  if (path === "/stats.json") {
    res.writeHead(200, { ...base, "Content-Type": "application/json" });
    res.end(JSON.stringify({ summary, downloads, visits }, null, 2));
    return true;
  }

  const days = [];
  for (let i = 29; i >= 0; i--) {
    const d = new Date(Date.now() - i * 864e5).toISOString().slice(0, 10);
    days.push({
      d,
      dl: humanD.filter((x) => x.ts.startsWith(d)).length,
      v: humanV.filter((x) => x.ts.startsWith(d)).length,
    });
  }
  const max = Math.max(1, ...days.map((x) => x.v), ...days.map((x) => x.dl));
  const list = (pairs) =>
    pairs
      .slice(0, 12)
      .map(([k, n]) => `<tr><td>${esc(k)}</td><td class="n">${n}</td></tr>`)
      .join("") || `<tr><td colspan="2" class="muted">No data yet</td></tr>`;
  const conv = summary.uniqueVisitors
    ? Math.round((summary.uniqueDownloaders / summary.uniqueVisitors) * 100)
    : 0;
  const recent =
    downloads
      .slice(-200)
      .reverse()
      .map(
        (d) => `<tr${d.bot ? ' class="bot"' : ""}>
      <td>${esc(d.ts.replace("T", " ").slice(0, 19))}</td><td class="mono">${esc(d.ip)}</td><td>${esc(d.country)}${d.city ? " · " + esc(d.city) : ""}</td>
      <td>${esc(d.file)}</td><td>${esc(d.os)} · ${esc(d.browser)}${d.bot ? " · bot" : ""}</td><td class="trunc" title="${esc(d.referer)}">${esc(d.referer)}</td>
      <td class="trunc" title="${esc(d.ua)}">${esc(d.ua)}</td></tr>`,
      )
      .join("") || `<tr><td colspan="7" class="muted">No downloads yet</td></tr>`;

  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex,nofollow"><title>Stats · Usage Bloom</title><link rel="icon" href="/media/favicon-64.png">
<style>
@font-face{font-family:Geist;src:url(/fonts/Geist-var.woff2) format("woff2");font-weight:100 900}
@font-face{font-family:"Geist Mono";src:url(/fonts/GeistMono-var.woff2) format("woff2");font-weight:100 900}
@font-face{font-family:"Instrument Serif";src:url(/fonts/InstrumentSerif-Italic.woff2) format("woff2");font-style:italic}
:root{--ink:#0C0B0A;--cream:#F4ECDF;--muted:rgba(244,236,223,.6);--line:rgba(244,236,223,.1)}
*{box-sizing:border-box}body{margin:0;background:var(--ink);color:var(--cream);font:400 15px/1.5 Geist,system-ui,sans-serif;letter-spacing:-.01em}
.wrap{max-width:1240px;margin:0 auto;padding:48px 28px 80px}h1{font-size:44px;letter-spacing:-.045em;margin:0 0 6px;font-weight:620}
h1 em{font-family:"Instrument Serif",serif;font-weight:400;background:linear-gradient(100deg,#F2B705,#E4572E,#FF6B5B,#A78BFA);-webkit-background-clip:text;background-clip:text;color:transparent}
.sub{color:var(--muted);margin:0 0 36px}.sub a{color:var(--cream)}
.kpis{display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin-bottom:28px}
.k{background:#131210;border:1px solid var(--line);border-radius:18px;padding:20px 22px}.k b{display:block;font-size:40px;letter-spacing:-.04em;font-weight:620;line-height:1.1}
.k span{font:500 11px/1 "Geist Mono",monospace;letter-spacing:.16em;text-transform:uppercase;color:var(--muted)}.k small{color:var(--muted)}
.card{background:#131210;border:1px solid var(--line);border-radius:18px;padding:22px;margin-bottom:12px}
h2{font:500 11.5px/1 "Geist Mono",monospace;letter-spacing:.18em;text-transform:uppercase;color:var(--muted);margin:0 0 18px}
.chart{display:flex;align-items:flex-end;gap:5px;height:150px}.day{flex:1;display:flex;flex-direction:column;justify-content:flex-end;gap:2px;position:relative}
.day i{display:block;border-radius:4px 4px 1px 1px}.day .v{background:rgba(244,236,223,.14)}.day .d{background:linear-gradient(#F2B705,#E4572E)}
.day:hover::after{content:attr(data-t);position:absolute;bottom:100%;left:50%;transform:translateX(-50%);white-space:nowrap;background:#000;padding:4px 8px;border-radius:6px;font-size:12px;margin-bottom:6px}
.legend{display:flex;gap:18px;margin-top:12px;color:var(--muted);font-size:13px}.legend i{display:inline-block;width:10px;height:10px;border-radius:3px;margin-right:6px;vertical-align:-1px}
.grid{display:grid;grid-template-columns:repeat(4,1fr);gap:12px}table{width:100%;border-collapse:collapse}
td,th{padding:9px 8px;border-top:1px solid var(--line);text-align:left;vertical-align:top}th{font:500 11px/1 "Geist Mono",monospace;letter-spacing:.12em;text-transform:uppercase;color:var(--muted);border-top:0}
.n{text-align:right;font-family:"Geist Mono",monospace}.mono{font-family:"Geist Mono",monospace;font-size:13px}.muted{color:var(--muted)}
.trunc{max-width:260px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--muted)}tr.bot td{opacity:.45}
.scroll{overflow-x:auto}.btns{display:flex;gap:8px;flex-wrap:wrap}.btns a{color:var(--cream);text-decoration:none;border:1px solid var(--line);border-radius:99px;padding:7px 14px;font-size:13px}
@media(max-width:900px){.kpis,.grid{grid-template-columns:1fr 1fr}}
</style></head><body><div class="wrap">
<h1>Usage <em>Bloom</em> · stats</h1>
<p class="sub">Everything below is logged on this server only. Bots are excluded from totals. Times are UTC. · <a href="/">Site</a></p>
<div class="kpis">
 <div class="k"><span>Downloads</span><b>${summary.downloadsHuman}</b><small>${summary.downloads} incl. bots</small></div>
 <div class="k"><span>Unique downloaders</span><b>${summary.uniqueDownloaders}</b><small>by IP</small></div>
 <div class="k"><span>Unique visitors</span><b>${summary.uniqueVisitors}</b><small>${summary.visitsHuman} page views</small></div>
 <div class="k"><span>Visitor → download</span><b>${conv}%</b><small>unique IPs</small></div>
</div>
<div class="card"><h2>Last 30 days</h2><div class="chart">${days.map((x) => `<div class="day" data-t="${x.d}: ${x.dl} downloads · ${x.v} views"><i class="v" style="height:${(x.v / max) * 140}px"></i><i class="d" style="height:${(x.dl / max) * 140}px"></i></div>`).join("")}</div>
<div class="legend"><span><i style="background:rgba(244,236,223,.3)"></i>Page views</span><span><i style="background:#E4572E"></i>Downloads</span></div></div>
<div class="grid">
 <div class="card"><h2>Countries</h2><table>${list(tally(humanD, "country"))}</table></div>
 <div class="card"><h2>OS · browser</h2><table>${list(tally(humanD, (r) => `${r.os} · ${r.browser}`))}</table></div>
 <div class="card"><h2>Referrers</h2><table>${list(
   tally(humanV, (r) => {
     try {
       return r.referer ? new URL(r.referer).host : "Direct";
     } catch {
       return r.referer;
     }
   }),
 )}</table></div>
 <div class="card"><h2>Files</h2><table>${list(tally(humanD, "file"))}</table></div>
</div>
<div class="card"><div style="display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;margin-bottom:14px"><h2 style="margin:0">Recent downloads</h2>
<div class="btns"><a href="/stats/downloads.csv">Downloads CSV</a><a href="/stats/visits.csv">Visits CSV</a><a href="/stats.json">JSON</a></div></div>
<div class="scroll"><table><tr><th>Time (UTC)</th><th>IP</th><th>Location</th><th>File</th><th>Device</th><th>Referrer</th><th>User agent</th></tr>${recent}</table></div></div>
</div></body></html>`;
  res.writeHead(200, {
    ...base,
    "Content-Type": "text/html; charset=utf-8",
    "Content-Security-Policy":
      "default-src 'none'; style-src 'unsafe-inline'; font-src 'self'; img-src 'self'; frame-ancestors 'none'",
  });
  res.end(html);
  return true;
}
