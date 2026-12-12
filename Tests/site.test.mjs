import test from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

async function launch(t, tracking = false) {
  const dir = await mkdtemp(join(tmpdir(), "usage-bloom-"));
  const user = "fixture";
  const pass = randomBytes(20).toString("hex");
  const auth = { Authorization: "Basic " + Buffer.from(user + ":" + pass).toString("base64") };
  const server = spawn(process.execPath, ["site/server.mjs"], {
    env: {
      ...process.env,
      HOST: "127.0.0.1",
      PORT: "0",
      DATA_DIR: dir,
      STATS_USER: tracking ? user : "",
      STATS_PASS: tracking ? pass : "",
    },
    stdio: ["ignore", "pipe", "inherit"],
  });
  t.after(async () => {
    if (server.exitCode === null) {
      const closed = once(server, "close");
      server.kill();
      await closed;
    }
    await rm(dir, { recursive: true, force: true });
  });
  const [line] = await once(server.stdout, "data", { signal: AbortSignal.timeout(8000) });
  const origin = String(line).trim().split(" ").at(-1);
  return { dir, auth, get: (path, opts) => fetch(origin + path, opts) };
}

test("site serves both films, all styles and the two installers without logging by default", async (t) => {
  const { get, dir } = await launch(t);
  const page = await get("/");
  assert.equal(page.status, 200);
  assert.match(page.headers.get("content-security-policy"), /frame-ancestors 'none'/);
  const html = await page.text();
  for (const match of html.matchAll(/(?:src|href|poster)="(\/[^"]+)"/g)) {
    const res = await get(match[1], { method: "HEAD" });
    assert.equal(res.status, 200, match[1]);
  }
  for (const name of ["menu", "touch"]) {
    const path = "/media/" + name + "-v2.mp4";
    const start = await get(path, { headers: { Range: "bytes=0-31" } });
    assert.equal(start.status, 206);
    assert.equal(start.headers.get("content-type"), "video/mp4");
    assert.match(start.headers.get("content-range"), /^bytes 0-31\//);
    assert.equal((await start.arrayBuffer()).byteLength, 32);
    assert.equal((await get(path, { headers: { Range: "bytes=500000000-" } })).status, 416);
  }
  for (const name of ["rings", "garden", "blooms", "bars", "numbers"]) {
    for (const variant of name === "numbers" ? ["", "-stacked"] : ["", "-stacked", "-compact"]) {
      for (const focus of ["", "-secondary"]) {
        const response = await get("/media/" + name + variant + focus + ".png", { method: "HEAD" });
        assert.equal(response.status, 200);
        assert.equal(response.headers.get("content-type"), "image/png");
      }
    }
  }
  for (const file of ["UsageBloom.dmg", "UsageBloom.zip"]) {
    const r = await get("/download/" + file, { method: "HEAD" });
    assert.equal(r.status, 200);
    assert.match(r.headers.get("content-disposition"), /attachment/);
    assert.match(r.headers.get("cache-control"), /no-store/);
  }
  assert.equal((await get("/stats")).status, 404);
  assert.deepEqual(await readdir(dir), []);
});

test("only allowlisted assets are served", async (t) => {
  const { get } = await launch(t);
  for (const file of [
    "/tracker.mjs",
    "/server.mjs",
    "/ecosystem.config.cjs",
    "/.env",
    "/README.md",
    "/%2e%2e%2fLICENSE",
    "/media/%2e%2e%2ftracker.mjs",
    "/download/.stats-password",
  ]) {
    assert.equal((await get(file)).status, 404, file);
  }
  assert.equal((await get("/%aa%")).status, 400);
  assert.equal((await get("/", { method: "POST" })).status, 405);
});

test("stats require authentication and ignore HEAD, checksum and resume requests", async (t) => {
  const { get, auth } = await launch(t, true);
  for (const path of ["/stats", "/stats.json", "/stats/visits.csv", "/stats/downloads.csv"]) {
    const response = await get(path);
    assert.equal(response.status, 401);
    assert.match(response.headers.get("cache-control"), /no-store/);
  }
  await (await get("/?ref=%3Dtest")).text();
  await get("/download/UsageBloom.zip", { method: "HEAD" });
  await (await get("/download/SHA256SUMS.txt")).text();
  for (const range of ["bytes=0-63", "bytes=64-127"]) {
    const r = await get("/download/UsageBloom.zip", { headers: { Range: range } });
    assert.equal(r.status, 206);
    await r.arrayBuffer();
  }
  let result;
  for (let i = 0; i < 30; i++) {
    await delay(20);
    result = await (await get("/stats.json", { headers: auth })).json();
    if (result.summary.downloads && result.summary.visits) break;
  }
  assert.equal(result.summary.downloads, 1);
  assert.equal(result.summary.visits, 1);
  assert.equal(result.downloads[0].file, "UsageBloom.zip");
  const csv = await (await get("/stats/visits.csv", { headers: auth })).text();
  assert.match(csv, /"'=test"/);
});
