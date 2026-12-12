"""Optional responsive and interaction tests. Requires Playwright and Chrome."""
from pathlib import Path
import os
import subprocess
import time

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
WIDTHS = [(1440, 1150), (390, 960), (320, 640), (768, 1024), (1024, 768), (1920, 1080)]


def wait_until(page, expression):
    # Evaluate directly. The site's CSP intentionally forbids string eval.
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        if page.evaluate(expression):
            return
        page.wait_for_timeout(80)
    page.screenshot(path=BUILD / "site-failure.jpg")
    status = page.locator("#film").evaluate(
        "v => ({paused:v.paused, error:v.error?.message, src:v.src, ready:v.readyState, open:v.closest('dialog').open})"
    )
    raise AssertionError((expression, status))


def check(page, base, width):
    problems = []
    page.on("pageerror", lambda error: problems.append(str(error)))
    page.on("response", lambda r: problems.append((r.status, r.url)) if r.status >= 400 else None)
    page.on("console", lambda m: problems.append(m.text) if m.type == "error" else None)
    page.goto(base, wait_until="networkidle")
    page.evaluate("document.fonts.ready")
    assert page.evaluate("document.documentElement.scrollWidth") <= width
    page.screenshot(path=BUILD / f"page-{width}.jpg", quality=94)
    assert page.locator(".meter-cell").count() == 4
    assert "Session 78%, Week 46%" in page.locator("#open-panel").get_attribute("aria-label")
    assert "rings-stacked.png" in page.locator(".meter-cell").first.get_attribute("style")
    for name in ["rings", "garden", "blooms", "bars", "numbers", "garden"]:
        style = page.locator(f"#inline-styles [data-style={name}]")
        style.click()
        assert style.get_attribute("aria-pressed") == "true"
        assert page.locator("#open-panel").evaluate("(el)=> el.scrollWidth <= el.clientWidth + 1")
    if width == 1440:
        wait_until(page, 'document.querySelector("#open-panel video").currentTime > 0.2')
        page.screenshot(path=BUILD / "garden-desktop.jpg", quality=94)
    else:
        assert page.locator("#open-panel video").evaluate("v => v.paused")
    page.locator("#options-link").click()
    assert page.locator("#panel").evaluate(
        """p => {
          const panel = p.getBoundingClientRect();
          const desktop = p.closest(".desktop").getBoundingClientRect();
          return panel.top >= desktop.top && panel.bottom <= desktop.bottom;
        }"""
    )
    page.locator("#stacked").uncheck()
    assert "garden.png" in page.locator(".meter-cell").first.get_attribute("style")
    assert not page.locator("#open-panel video").count()
    page.locator("#stacked").check()
    page.locator("#numbers").uncheck()
    assert page.locator("#stacked").is_disabled()
    page.select_option("#focus", "1")
    page.locator('[data-provider="3"]').uncheck()
    assert page.locator(".meter-cell").count() == 3
    page.locator("#customize").click()
    page.locator("#open-panel").click()
    assert not page.locator("#panel").is_visible()
    page.locator("#open-panel").click()
    if width in [1440, 390]:
        page.locator("[data-film=menu]").click()
        wait_until(page, 'document.querySelector("#film").currentTime > 0.15')
        page.locator("#other-film").click()
        wait_until(page, 'document.querySelector("#film").currentTime > 0.15 && document.querySelector("#film").src.includes("touch")')
        page.keyboard.press("Escape")
        assert not page.locator("#player").is_visible()
        page.locator("#motion").scroll_into_view_if_needed()
        if width == 390:
            page.locator("#motion").click()
        wait_until(page, 'document.querySelector("#strip").currentTime > 0.05')
        page.locator("#motion").click()
        assert page.locator("#strip").evaluate("v=>v.paused")
        page.locator("details:nth-of-type(2) summary").click()
    assert not problems, problems
    print(f"{width}px passed")


def main():
    BUILD.mkdir(exist_ok=True)
    env = dict(os.environ, HOST="127.0.0.1", PORT="0", STATS_USER="", STATS_PASS="")
    server = subprocess.Popen(["node", "site/server.mjs"], cwd=ROOT, env=env, stdout=subprocess.PIPE, text=True)
    try:
        base = server.stdout.readline().strip().split()[-1]
        with sync_playwright() as pw:
            # Drive the media clock without requiring a hardware audio device on a locked Mac.
            browser = pw.chromium.launch(channel="chrome", headless=True, args=["--disable-audio-output"])
            for width, height in WIDTHS:
                page = browser.new_page(viewport={"width": width, "height": height}, device_scale_factor=1,
                                        reduced_motion="no-preference" if width == 1440 else "reduce")
                check(page, base, width)
                page.close()
            browser.close()
    finally:
        server.terminate()
        server.wait()


if __name__ == "__main__":
    main()
