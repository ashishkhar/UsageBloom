// Usage Bloom — tiny static server (no dependencies).
// Serves ./ with correct MIME types, byte ranges (video seeking), gzip for text,
// cache headers, and strict security headers. Binds to 127.0.0.1 behind Traefik.
import { createServer } from "node:http";
import { createReadStream, realpathSync, statSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { extname, join, sep } from "node:path";
import { gzipSync } from "node:zlib";
import { fileURLToPath } from "node:url";
import { trackDownload, trackVisit, handleStats } from "./tracker.mjs";

const ROOT = realpathSync(fileURLToPath(new URL(".", import.meta.url)));
const PORT = Number(process.env.PORT || 3030);
const HOST = process.env.HOST || "127.0.0.1";

const TYPES = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".webp": "image/webp",
  ".ico": "image/x-icon",
  ".mp4": "video/mp4",
  ".woff2": "font/woff2",
  ".txt": "text/plain; charset=utf-8",
  ".xml": "application/xml; charset=utf-8",
  ".dmg": "application/x-apple-diskimage",
  ".zip": "application/zip",
};
const TEXT = new Set([".html", ".css", ".js", ".json", ".svg", ".txt", ".xml"]);
// Explicit public paths keep configuration, private logs and source outside HTTP responses.
const PUBLIC =
  /^\/(?:index\.html|404\.html|style\.css|app\.js|fonts\/[\w-]+\.woff2|media\/(?:icons\/)?[\w-]+\.(?:png|jpg|webp|mp4|svg)|download\/(?:UsageBloom\.(?:dmg|zip)|SHA256SUMS\.txt))$/;
const INSTALLER = /^\/download\/UsageBloom\.(?:dmg|zip)$/;

const CSP = [
  "default-src 'self'",
  "object-src 'none'",
  "img-src 'self' data:",
  "media-src 'self'",
  "font-src 'self'",
  "style-src 'self' 'unsafe-inline'",
  "script-src 'self'",
  "connect-src 'self'",
  "frame-ancestors 'none'",
  "base-uri 'self'",
  "form-action 'none'",
].join("; ");

const gzCache = new Map();

function headersFor(path, ext) {
  const h = {
    "Content-Type": TYPES[ext] || "application/octet-stream",
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "strict-origin-when-cross-origin",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
    "Cross-Origin-Opener-Policy": "same-origin",
  };
  if (ext === ".html") {
    h["Cache-Control"] = "no-cache";
    h["Content-Security-Policy"] = CSP;
    h["X-Frame-Options"] = "DENY";
  } else if (path.startsWith("/download/")) {
    h["Cache-Control"] = "private, no-store"; // every download must reach the origin so it can be counted
    h["Content-Disposition"] = `attachment; filename="${path.split("/").pop()}"`;
  } else if (path.startsWith("/fonts/") || path.startsWith("/media/")) {
    h["Cache-Control"] = "public, max-age=604800, stale-while-revalidate=86400";
  } else {
    h["Cache-Control"] = "public, max-age=3600";
  }
  return h;
}

async function send404(res) {
  try {
    const body = await readFile(join(ROOT, "404.html"));
    res.writeHead(404, headersFor("/404.html", ".html"));
    res.end(body);
  } catch {
    res.writeHead(404, { "Content-Type": "text/plain" });
    res.end("Not found");
  }
}

const server = createServer(async (req, res) => {
  try {
    if (req.method !== "GET" && req.method !== "HEAD") {
      res.writeHead(405, { Allow: "GET, HEAD" });
      return res.end();
    }
    let path;
    try {
      path = decodeURIComponent(new URL(req.url, "http://x").pathname);
    } catch {
      res.writeHead(400);
      return res.end();
    }
    if (path.startsWith("/stats") && (await handleStats(req, res, path))) return;
    if (path === "/") path = "/index.html";
    if (!PUBLIC.test(path)) return send404(res);
    let st, file;
    try {
      file = realpathSync(join(ROOT, path));
      if (!file.startsWith(ROOT + sep)) return send404(res);
      st = statSync(file);
    } catch {
      return send404(res);
    }
    if (!st.isFile()) return send404(res);
    const ext = extname(file).toLowerCase();
    const h = headersFor(path, ext);
    if (path === "/index.html") trackVisit(req, "/");
    const isDownload = INSTALLER.test(path);
    const etag = `"${st.size.toString(36)}-${Math.floor(st.mtimeMs).toString(36)}"`;
    // Downloads never answer 304 (and carry no validators), so every fetch is counted.
    if (!path.startsWith("/download/")) {
      h["ETag"] = etag;
      h["Last-Modified"] = st.mtime.toUTCString();
      if (req.headers["if-none-match"] === etag) {
        res.writeHead(304, h);
        return res.end();
      }
    }

    // gzip small text files
    if (TEXT.has(ext) && /\bgzip\b/.test(req.headers["accept-encoding"] || "")) {
      let entry = gzCache.get(file);
      if (!entry || entry.mtime !== st.mtimeMs) {
        entry = { mtime: st.mtimeMs, body: gzipSync(await readFile(file), { level: 9 }) };
        gzCache.set(file, entry);
      }
      h["Content-Encoding"] = "gzip";
      h["Vary"] = "Accept-Encoding";
      h["Content-Length"] = entry.body.length;
      res.writeHead(200, h);
      return res.end(req.method === "HEAD" ? undefined : entry.body);
    }

    h["Accept-Ranges"] = "bytes";
    const range = req.headers.range && /^bytes=(\d*)-(\d*)$/.exec(req.headers.range);
    if (range) {
      let start = range[1] === "" ? Math.max(0, st.size - Number(range[2])) : Number(range[1]);
      let end = range[1] === "" || range[2] === "" ? st.size - 1 : Number(range[2]);
      if (isNaN(start) || start < 0 || start >= st.size || end < start) {
        res.writeHead(416, { "Content-Range": `bytes */${st.size}` });
        return res.end();
      }
      end = Math.min(end, st.size - 1);
      h["Content-Range"] = `bytes ${start}-${end}/${st.size}`;
      h["Content-Length"] = end - start + 1;
      res.writeHead(206, h);
      if (isDownload) trackDownload(req, path, 206, { start });
      if (req.method === "HEAD") return res.end();
      return createReadStream(file, { start, end })
        .on("error", () => res.destroy())
        .pipe(res);
    }
    h["Content-Length"] = st.size;
    res.writeHead(200, h);
    if (isDownload) trackDownload(req, path, 200, null);
    if (req.method === "HEAD") return res.end();
    createReadStream(file)
      .on("error", () => res.destroy())
      .pipe(res);
  } catch (err) {
    console.error(err);
    if (!res.headersSent) {
      res.writeHead(500, { "Content-Type": "text/plain" });
      res.end("Server error");
    } else res.destroy();
  }
});

server.listen(PORT, HOST, () => console.log(`usage-bloom on http://${HOST}:${server.address().port}`));
