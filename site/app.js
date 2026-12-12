"use strict";

const $ = (selector) => document.querySelector(selector);
const reduced = matchMedia("(prefers-reduced-motion: reduce)");
const data = [
  ["Claude", "claude", "Claude Code login", "#ff9561", [78, 46], ["2h 33m", "3d 2h"], [51, 44]],
  ["Codex", "codex", "Codex login", "#54dcaa", [61, 82], ["1h 42m", "4d 21h"], [34, 70]],
  ["Cursor", "cursor", "Cursor login", "#82c8ff", [42, 67], ["10d 12h", "10d 12h"], [35, 35]],
  ["Gemini", "antigravity", "Antigravity login", "#bea2ff", [88, 73], ["3h 36m", "3d 21h"], [72, 55]],
];
const styles = {
  rings: [19, "The arc around each app shows how much quota you have left."],
  garden: [60, "A tiny vine tracks each provider. In the app, the flowers move with your usage."],
  blooms: [19, "Each bright petal represents about ten percent of your remaining quota."],
  bars: [39, "Compare providers by the length of each bar."],
  numbers: [15, "Just the app icons and percentages. The dropdown keeps the details."],
};
const enabled = new Set(data.map((_, i) => i));
let style = "rings";
const row = $("#open-panel");
const panel = $("#panel");
const options = $("#options");
const focusMenu = $("#focus");
const numbers = $("#numbers");
const stacked = $("#stacked");
const mono = $("#mono");
const inlineStyles = $("#inline-styles");
for (const option of document.querySelectorAll(".styles button")) {
  inlineStyles.append(option.cloneNode(true));
}
const garden = document.createElement("video");
garden.muted = true;
garden.playsInline = true;
garden.loop = true;
garden.setAttribute("aria-hidden", "true");
garden.preload = "none";
garden.src = "/media/garden-v2.mp4?v=2.0.1";
let showGarden = false;
let menuVisible = false;
let motion = !reduced.matches;

function element(tag, content = "", name = "") {
  const item = document.createElement(tag);
  if (name) item.className = name;
  if (content) item.textContent = content;
  return item;
}

// Each sprite comes from MenuMeters in the shipping Swift app. Clip to one
// provider at a time, allowing the lowest-window view to mix the two strips.
function meters() {
  const labels = numbers.checked || style === "numbers";
  const both = labels && stacked.checked;
  const width = styles[style][0] + (both ? 46 : labels ? 34 : 0);
  const total = (width + 6) * data.length - 6;
  const legend = [];
  garden.pause();
  row.replaceChildren();
  for (const [i, [name, , , , percentages]] of data.entries()) {
    if (!enabled.has(i)) continue;
    const second = focusMenu.value === "2" ? percentages[1] < percentages[0] : focusMenu.value === "1";
    const suffix = (both ? "-stacked" : labels ? "" : "-compact") + (second ? "-secondary" : "");
    const cell = element("span", "", "meter-cell");
    cell.setAttribute("aria-hidden", "true");
    cell.style.backgroundImage = "url(/media/" + style + suffix + ".png)";
    cell.style.backgroundSize = (total / width) * 100 + "% 100%";
    cell.style.backgroundPosition = (i / (data.length - 1)) * 100 + "% 50%";
    cell.style.width = width + "px";
    cell.style.aspectRatio = width + "/20";
    row.append(cell);
    const tags = i === 2 ? ["Cursor", "Other"] : ["Session", "Week"];
    const reading = both
      ? percentages.map((value, j) => tags[j] + " " + value + "%").join(", ")
      : percentages[Number(second)] + "%";
    legend.push(name + " " + reading);
  }
  showGarden = style === "garden" && enabled.size === data.length && both && focusMenu.value === "0";
  if (showGarden) row.append(garden);
  syncGarden();
  row.setAttribute("aria-label", "Toggle preview. Remaining quota, " + legend.join(", "));
  row.style.filter = mono.checked && style !== "garden" ? "grayscale(1)" : "";
  numbers.disabled = style === "numbers";
  stacked.disabled = !labels;
  mono.disabled = style === "garden";
  for (const input of options.querySelectorAll("[data-provider]")) {
    input.disabled = input.checked && enabled.size === 1;
  }
  for (const item of $("#readings").children) item.hidden = !enabled.has(Number(item.dataset.index));
}

for (const [i, [name, icon, source, color, remaining, times, paces]] of data.entries()) {
  const group = element("div");
  group.dataset.index = i;
  const head = element("div", "", "provider");
  const logo = element("img");
  logo.src = "/media/icons/" + icon + ".png";
  logo.alt = "";
  head.append(logo, name, element("small", source));
  group.append(head);
  remaining.forEach((value, j) => {
    const line = element("div", "", "quota");
    const bar = element("i");
    bar.style.setProperty("--color", color);
    bar.style.setProperty("--value", value + "%");
    bar.style.setProperty("--pace", paces[j] + "%");
    const label = (i === 2 ? ["Cursor", "Other"] : ["5 hours", "Weekly"])[j];
    line.title = label + " · " + value + "% left · Resets in " + times[j] + " · Even pace " + paces[j] + "%";
    line.append(element("span", label), bar, element("b", value + "%"), element("time", times[j]));
    group.append(line);
  });
  $("#readings").append(group);
  const label = element("label", name);
  const input = element("input");
  input.type = "checkbox";
  input.setAttribute("role", "switch");
  input.checked = true;
  input.dataset.provider = i;
  input.addEventListener("change", () => {
    if (input.checked) enabled.add(i);
    else if (enabled.size > 1) enabled.delete(i);
    input.checked = enabled.has(i);
  });
  label.append(input);
  options.insertBefore(label, focusMenu.parentElement);
}
meters();
options.addEventListener("change", meters);

function syncGarden() {
  if (showGarden && menuVisible && motion && !document.hidden && !$("#player").open) {
    garden.play().catch(() => row.classList.remove("animate-garden"));
  } else {
    garden.pause();
    row.classList.remove("animate-garden");
  }
}
garden.addEventListener("playing", () => row.classList.add("animate-garden"));
garden.addEventListener("error", () => row.classList.remove("animate-garden"));
new IntersectionObserver(([entry]) => {
  menuVisible = entry.isIntersecting;
  syncGarden();
}).observe(row);
function customize(on) {
  inlineStyles.hidden = on;
  options.hidden = !on;
  $("#readings").hidden = on;
  $("#customize").setAttribute("aria-expanded", String(on));
  $("#customize").setAttribute("aria-label", on ? "Done customizing" : "Customize sample menu");
  $("#customize svg").style.display = on ? "none" : "";
  $("#customize span").hidden = !on;
  $("#panel-title").textContent = on ? "Customize" : "Usage Bloom";
  $("#options-link").hidden = on;
}
function openPanel(on) {
  panel.hidden = !on;
  row.setAttribute("aria-expanded", String(on));
  if (on) customize(false);
}
row.addEventListener("click", () => openPanel(panel.hidden));
$("#customize").addEventListener("click", () => customize(options.hidden));
$("#options-link").addEventListener("click", () => {
  customize(true);
  $("#customize").focus({ preventScroll: true });
});
panel.addEventListener("keydown", (event) => {
  if (event.key === "Escape") {
    openPanel(false);
    row.focus({ preventScroll: true });
  }
});
for (const button of document.querySelectorAll("[data-style]")) {
  button.addEventListener("click", () => {
    style = button.dataset.style;
    for (const other of document.querySelectorAll("[data-style]"))
      other.setAttribute("aria-pressed", String(style === other.dataset.style));
    $("#style-note").textContent = styles[style][1];
    meters();
    if (!reduced.matches)
      row.animate(
        [
          { opacity: 0.35, transform: "translateY(2px)" },
          { opacity: 1, transform: "none" },
        ],
        { duration: 250 },
      );
    // On small screens keep the control and its result in the same viewport.
    if (row.getBoundingClientRect().top < 0) $("#preview").scrollIntoView({ block: "start" });
  });
}

const strip = $("#strip");
for (const [index, keys] of [
  "~ 1 2 3 4 5 6 7 8 9 0 - = delete",
  "tab Q W E R T Y U I O P [ ] \\",
].entries()) {
  for (const key of keys.split(" ")) {
    document.querySelectorAll(".keyRow")[index].append(element("i", key, key.length > 1 ? "long" : ""));
  }
}

const player = $("#player");
const film = $("#film");
let filmName = "";
let sourceButton;
function playFilm(which) {
  filmName = which;
  if (!player.open) player.showModal();
  $("#film-title").textContent = which === "menu" ? "Menu Bar" : "Touch Bar";
  $("#other-film").textContent = which === "menu" ? "Watch Touch Bar" : "Watch Menu Bar";
  film.poster = "/media/" + which + "-poster.jpg?v=2.0.1";
  film.src = "/media/" + which + "-v2.mp4?v=2.0.1";
  film.play().catch(() => {
    /* Keep native controls available when autoplay is restricted. */
  });
  updateMotion();
}
for (const link of document.querySelectorAll("[data-film]")) {
  link.addEventListener("click", (event) => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || typeof player.showModal !== "function") return;
    event.preventDefault();
    sourceButton = link;
    playFilm(link.dataset.film);
  });
}
$("#other-film").addEventListener("click", () => playFilm(filmName === "menu" ? "touch" : "menu"));
$("#close").addEventListener("click", () => player.close());
player.addEventListener("click", (event) => {
  if (event.target === player) player.close();
});
player.addEventListener("close", () => {
  film.pause();
  film.removeAttribute("src");
  film.load();
  sourceButton?.focus({ preventScroll: true });
  updateMotion();
});

let visible = false;
const motionButton = $("#motion");
function updateMotion() {
  syncGarden();
  motionButton.textContent = motion ? "Pause animation" : "Play animation";
  if (motion && visible && !document.hidden && !player.open) {
    strip.play().catch((error) => {
      if (error.name !== "AbortError") {
        motion = false;
        motionButton.textContent = "Play animation";
      }
    });
  } else strip.pause();
  requestPollen();
}
motionButton.addEventListener("click", () => {
  motion = !motion;
  updateMotion();
});
new IntersectionObserver(([entry]) => {
  visible = entry.isIntersecting;
  updateMotion();
}).observe(strip);
document.addEventListener("visibilitychange", updateMotion);
reduced.addEventListener("change", () => {
  motion = !reduced.matches;
  updateMotion();
});

// A few points of pollen catch the pointer. The textured illustration itself is static.
const canvas = $("#pollen");
const context = canvas.getContext("2d");
let drawing = false;
let heroVisible = false;
let mx = -900;
let my = -900;
let last = 0;
const seeds = Array.from({ length: 92 }, (_, i) => ({
  x: i % 2 ? ((i * 0.61803) % 1) * 0.34 : 1 - ((i * 0.61803) % 1) * 0.34,
  y: (i * 0.41421) % 1,
  r: 0.6 + ((i * 0.741) % 1) * 1.65,
}));
function sizeCanvas() {
  const dpr = Math.min(devicePixelRatio, 2);
  canvas.width = Math.floor(canvas.clientWidth * dpr);
  canvas.height = Math.floor(canvas.clientHeight * dpr);
  context.setTransform(dpr, 0, 0, dpr, 0, 0);
}
function requestPollen() {
  if (drawing || !heroVisible || !motion || reduced.matches || document.hidden || player.open) return;
  drawing = true;
  requestAnimationFrame(paint);
}
function paint(now) {
  drawing = false;
  if (now - last > 1000 / 24) {
    last = now;
    const t = now * 0.00068;
    const w = canvas.clientWidth;
    const h = canvas.clientHeight;
    context.clearRect(0, 0, w, h);
    seeds.forEach(({ x, y, r }, i) => {
      const px = x * w + 16 * Math.sin(t + i);
      const py = h * y + 30 * Math.cos(t * 0.6 + i * 2.3);
      const force = Math.exp(-((mx - px) ** 2 + (my - py) ** 2) / 8500);
      context.beginPath();
      context.fillStyle = x < 0.5 ? "#ffbb73" : "#c4bcff";
      context.globalAlpha = 0.39 + 0.31 * Math.sin(t * 1.8 + i * 1.7);
      context.arc(px + (px - mx) * force, py + (py - my) * force, r, 0, Math.PI * 2);
      context.fill();
    });
  }
  requestPollen();
}
new ResizeObserver(sizeCanvas).observe(canvas);
new IntersectionObserver(([entry]) => {
  heroVisible = entry.isIntersecting;
  requestPollen();
}).observe(canvas);
$(".hero").addEventListener(
  "pointermove",
  (event) => {
    const box = canvas.getBoundingClientRect();
    mx = event.clientX - box.left;
    my = event.clientY - box.top;
  },
  { passive: true },
);
updateMotion();
