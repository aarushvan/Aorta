#!/usr/bin/env node
// Dependency-free test for site/download.js using mocked DOM and fetch.
// Verifies OS detection (macOS, Intel/arm64 hints, iPad, Windows, unknown),
// offline/error fallback, release link/size updates, and incomplete responses.

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const here = path.dirname(fileURLToPath(import.meta.url));
const scriptPath = path.resolve(here, "..", "site", "download.js");
const source = fs.readFileSync(scriptPath, "utf8");
const compiled = new vm.Script(source, { filename: scriptPath });

const RELEASE_PREFIX = "https://github.com/aarushvan/Aorta/releases/download/";
const FALLBACK_RELEASE = RELEASE_PREFIX + "v0.1.1/";
const LATEST_API = "https://api.github.com/repos/aarushvan/Aorta/releases/latest";

const STATIC_LINKS = {
  exe: FALLBACK_RELEASE + "Aorta-Setup-0.1.1-x64.exe",
  zip: FALLBACK_RELEASE + "Aorta-0.1.1-windows-x64.zip",
  dmg: FALLBACK_RELEASE + "Aorta-0.1.1-macos-arm64-unsigned.dmg",
  source: FALLBACK_RELEASE + "Aorta-0.1.1-source.zip",
  sums: FALLBACK_RELEASE + "SHA256SUMS.txt",
};

const STATIC_SIZES = {
  exe: "6.13 MiB",
  zip: "5.61 MiB",
  dmg: "6.33 MiB",
};

function makeAnchor({ href, title = "", label = null, isDownload = false }) {
  const labelEl = label === null ? null : { textContent: label };
  return {
    href,
    title,
    target: "",
    rel: "",
    isDownload,
    labelEl,
    querySelector(selector) {
      if (selector === ".btn-label") return labelEl;
      return null;
    },
  };
}

function makeTab(id, selected) {
  const tab = {
    id,
    selected: Boolean(selected),
    clicks: 0,
    getAttribute(name) {
      if (name === "aria-selected") return this.selected ? "true" : "false";
      return null;
    },
    setAttribute(name, value) {
      if (name === "aria-selected") this.selected = value === "true";
    },
    click() {
      this.clicks += 1;
      this.selected = true;
    },
  };
  return tab;
}

function createDom() {
  const root = { dataset: {} };
  const osNote = { textContent: "" };
  const tabWindows = makeTab("tab-windows", true);
  const tabMac = makeTab("tab-mac", false);
  const tabs = [tabWindows, tabMac];

  // Mirror the links and size spans used by site/index.html.
  const heroDownload = makeAnchor({ href: "#setup", label: "get aorta", isDownload: true });
  const asideDownload = makeAnchor({ href: "#setup", label: "get aorta", isDownload: true });
  const outroDownload = makeAnchor({ href: "#setup", label: "get aorta", isDownload: true });
  const setupExe = makeAnchor({ href: STATIC_LINKS.exe });
  const setupZip = makeAnchor({ href: STATIC_LINKS.zip });
  const setupSumsWin = makeAnchor({ href: STATIC_LINKS.sums });
  const setupDmg = makeAnchor({ href: STATIC_LINKS.dmg });
  const setupSumsMac = makeAnchor({ href: STATIC_LINKS.sums });
  const setupSource = makeAnchor({ href: STATIC_LINKS.source });
  const faqSums = makeAnchor({ href: STATIC_LINKS.sums });
  const unrelatedLatest = makeAnchor({ href: "https://github.com/aarushvan/Aorta/releases/latest" });
  const unrelatedRepo = makeAnchor({ href: "https://github.com/aarushvan/Aorta" });

  const allAnchors = [
    heroDownload,
    asideDownload,
    outroDownload,
    setupExe,
    setupZip,
    setupSumsWin,
    setupDmg,
    setupSumsMac,
    setupSource,
    faqSums,
    unrelatedLatest,
    unrelatedRepo,
  ];
  const downloadLinks = allAnchors.filter((a) => a.isDownload);

  const sizeEls = [
    { dataset: { size: "zip" }, textContent: STATIC_SIZES.zip },
    { dataset: { size: "exe" }, textContent: STATIC_SIZES.exe },
    { dataset: { size: "zip" }, textContent: STATIC_SIZES.zip },
    { dataset: { size: "dmg" }, textContent: STATIC_SIZES.dmg },
    { dataset: { size: "exe" }, textContent: STATIC_SIZES.exe },
    { dataset: { size: "zip" }, textContent: STATIC_SIZES.zip },
    { dataset: { size: "dmg" }, textContent: STATIC_SIZES.dmg },
  ];

  const byId = new Map([
    ["os-note", osNote],
    ["tab-windows", tabWindows],
    ["tab-mac", tabMac],
  ]);

  const origTabMacClick = tabMac.click.bind(tabMac);
  tabMac.click = () => {
    for (const t of tabs) t.selected = false;
    origTabMacClick();
  };
  const origTabWinClick = tabWindows.click.bind(tabWindows);
  tabWindows.click = () => {
    for (const t of tabs) t.selected = false;
    origTabWinClick();
  };

  const document = {
    documentElement: root,
    getElementById(id) {
      return byId.get(id) || null;
    },
    querySelectorAll(selector) {
      if (selector === "[data-download]") return downloadLinks;
      if (selector === "[data-size]") return sizeEls;
      const prefixMatch = selector.match(/^a\[href\^="([^"]+)"\]$/);
      if (prefixMatch) {
        const prefix = prefixMatch[1];
        return allAnchors.filter((a) => a.href.startsWith(prefix));
      }
      throw new Error(`Unexpected selector in download.js: ${selector}`);
    },
  };

  return {
    document,
    root,
    osNote,
    tabWindows,
    tabMac,
    downloadLinks,
    sizeEls,
    links: {
      heroDownload,
      asideDownload,
      outroDownload,
      setupExe,
      setupZip,
      setupSumsWin,
      setupDmg,
      setupSumsMac,
      setupSource,
      faqSums,
      unrelatedLatest,
      unrelatedRepo,
    },
  };
}

async function flushMicrotasks(turns = 10) {
  for (let i = 0; i < turns; i++) {
    await new Promise((resolve) => setImmediate(resolve));
  }
}

function makeResponse({ ok = true, status = 200, body, jsonError = null }) {
  return {
    ok,
    status,
    async json() {
      if (jsonError) throw jsonError;
      return body;
    },
  };
}

function offlineFetch() {
  return async () => {
    throw new TypeError("Failed to fetch");
  };
}

function completeRelease(version, { dmgSuffix = "-macos-arm64-unsigned.dmg", extraAssets = [] } = {}) {
  return {
    tag_name: "v" + version,
    assets: [
      { name: `Aorta-Setup-${version}-x64.exe`, size: 7340032 }, // 7.00 MiB
      { name: `Aorta-${version}-windows-x64.zip`, size: 6291456 }, // 6.00 MiB
      { name: `Aorta-${version}${dmgSuffix}`, size: 8126464 }, // 7.75 MiB
      { name: `Aorta-${version}-source.zip`, size: 12582912 }, // 12.00 MiB
      { name: "SHA256SUMS.txt", size: 512 },
      ...extraAssets,
    ],
  };
}

async function runScenario({ navigator = {}, fetchImpl = offlineFetch() }) {
  const dom = createDom();
  const fetchCalls = [];
  const wrappedFetch = async (url, opts) => {
    fetchCalls.push({ url, opts });
    return fetchImpl(url, opts);
  };
  const windowObj = { navigator };
  const sandbox = {
    window: windowObj,
    document: dom.document,
    navigator,
    fetch: wrappedFetch,
  };
  const context = vm.createContext(sandbox);
  compiled.runInContext(context);
  await flushMicrotasks();
  return { ...dom, fetchCalls };
}

function assertStaticReleaseIntact(res) {
  assert.equal(res.links.setupExe.href, STATIC_LINKS.exe);
  assert.equal(res.links.setupZip.href, STATIC_LINKS.zip);
  assert.equal(res.links.setupDmg.href, STATIC_LINKS.dmg);
  assert.equal(res.links.setupSource.href, STATIC_LINKS.source);
  assert.equal(res.links.setupSumsWin.href, STATIC_LINKS.sums);
  assert.equal(res.links.setupSumsMac.href, STATIC_LINKS.sums);
  assert.equal(res.links.faqSums.href, STATIC_LINKS.sums);
  for (const el of res.sizeEls) {
    assert.equal(el.textContent, STATIC_SIZES[el.dataset.size]);
  }
}

const tests = [];
function test(name, fn) {
  tests.push({ name, fn });
}

test("macOS Apple silicon detection and tab switch", async () => {
  const res = await runScenario({
    navigator: {
      platform: "MacIntel",
      userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15",
      maxTouchPoints: 0,
    },
  });
  assert.equal(res.root.dataset.os, "mac");
  assert.equal(res.osNote.textContent, "detected macos · apple silicon dmg");
  assert.equal(res.tabMac.clicks, 1);
  assert.equal(res.tabMac.selected, true);
  assert.equal(res.tabWindows.clicks, 0);
  assert.equal(res.tabWindows.selected, false);
  for (const link of res.downloadLinks) {
    assert.equal(link.href, STATIC_LINKS.dmg);
    assert.equal(link.target, "_blank");
    assert.equal(link.rel, "noopener");
    assert.match(link.title, /0\.1\.1/);
    assert.equal(link.labelEl.textContent, "download for macOS");
  }
  assertStaticReleaseIntact(res);
});

test("macOS Intel Client Hints flags Apple silicon requirement", async () => {
  const res = await runScenario({
    navigator: {
      platform: "MacIntel",
      userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Chrome/131.0.0.0",
      userAgentData: {
        platform: "macOS",
        async getHighEntropyValues(hints) {
          assert.deepEqual(Array.from(hints), ["architecture"]);
          return { architecture: "x86" };
        },
      },
    },
  });
  assert.equal(res.root.dataset.os, "mac");
  assert.equal(res.osNote.textContent, "intel mac · needs apple silicon");
});

test("macOS arm64 Client Hints keeps Apple silicon note", async () => {
  const res = await runScenario({
    navigator: {
      platform: "MacIntel",
      userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Chrome/131.0.0.0",
      userAgentData: {
        platform: "macOS",
        async getHighEntropyValues() {
          return { architecture: "arm" };
        },
      },
    },
  });
  assert.equal(res.root.dataset.os, "mac");
  assert.equal(res.osNote.textContent, "detected macos · apple silicon dmg");
});

test("macOS Client Hints rejection falls back silently", async () => {
  const res = await runScenario({
    navigator: {
      platform: "MacIntel",
      userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Chrome/131.0.0.0",
      userAgentData: {
        platform: "macOS",
        async getHighEntropyValues() {
          throw new Error("denied");
        },
      },
    },
  });
  assert.equal(res.root.dataset.os, "mac");
  assert.equal(res.osNote.textContent, "detected macos · apple silicon dmg");
});

test("iPad desktop mode (MacIntel + touch) is not treated as macOS", async () => {
  const res = await runScenario({
    navigator: {
      platform: "MacIntel",
      userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Safari/604.1",
      maxTouchPoints: 5,
    },
  });
  assert.equal(res.root.dataset.os, "other");
  assert.equal(res.osNote.textContent, "pick windows or macos below");
  assert.equal(res.tabMac.clicks, 0);
  assert.equal(res.tabWindows.clicks, 0);
  for (const link of res.downloadLinks) {
    assert.equal(link.href, "#setup");
    assert.equal(link.labelEl.textContent, "get aorta");
  }
});

test("iPad UA token is not treated as macOS even without touch points", async () => {
  const res = await runScenario({
    navigator: {
      platform: "iPad",
      userAgent: "Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15",
      maxTouchPoints: 0,
    },
  });
  assert.equal(res.root.dataset.os, "other");
  assert.equal(res.osNote.textContent, "pick windows or macos below");
  assert.equal(res.tabMac.clicks, 0);
  assert.equal(res.tabWindows.clicks, 0);
});

test("Windows detection updates download buttons without re-clicking selected tab", async () => {
  const res = await runScenario({
    navigator: {
      platform: "Win32",
      userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
    },
  });
  assert.equal(res.root.dataset.os, "windows");
  assert.equal(res.osNote.textContent, "detected windows · installer");
  assert.equal(res.tabWindows.clicks, 0);
  assert.equal(res.tabWindows.selected, true);
  assert.equal(res.tabMac.clicks, 0);
  for (const link of res.downloadLinks) {
    assert.equal(link.href, STATIC_LINKS.exe);
    assert.equal(link.target, "_blank");
    assert.equal(link.rel, "noopener");
    assert.match(link.title, /0\.1\.1/);
    assert.equal(link.labelEl.textContent, "download for Windows");
  }
  assertStaticReleaseIntact(res);
});

test("Windows detection via userAgentData platform", async () => {
  const res = await runScenario({
    navigator: {
      platform: "",
      userAgent: "",
      userAgentData: { platform: "Windows" },
    },
  });
  assert.equal(res.root.dataset.os, "windows");
  assert.equal(res.osNote.textContent, "detected windows · installer");
});

test("unknown platform keeps default setup links", async () => {
  const res = await runScenario({
    navigator: {
      platform: "Linux x86_64",
      userAgent: "Mozilla/5.0 (X11; Linux x86_64) Gecko/20100101 Firefox/133.0",
    },
  });
  assert.equal(res.root.dataset.os, "other");
  assert.equal(res.osNote.textContent, "pick windows or macos below");
  assert.equal(res.tabMac.clicks, 0);
  assert.equal(res.tabWindows.clicks, 0);
  for (const link of res.downloadLinks) {
    assert.equal(link.href, "#setup");
    assert.equal(link.target, "");
    assert.equal(link.rel, "");
    assert.equal(link.labelEl.textContent, "get aorta");
  }
  assertStaticReleaseIntact(res);
});

test("offline fetch failure keeps static links and sizes", async () => {
  const res = await runScenario({
    navigator: {
      platform: "Win32",
      userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
    },
    fetchImpl: offlineFetch(),
  });
  assert.equal(res.fetchCalls.length, 1);
  assert.equal(res.fetchCalls[0].url, LATEST_API);
  assert.equal(res.fetchCalls[0].opts.referrerPolicy, "no-referrer");
  for (const link of res.downloadLinks) {
    assert.equal(link.href, STATIC_LINKS.exe);
    assert.match(link.title, /0\.1\.1/);
  }
  assertStaticReleaseIntact(res);
});

test("non-OK GitHub response keeps static links and sizes", async () => {
  const res = await runScenario({
    navigator: { platform: "Linux x86_64", userAgent: "Mozilla/5.0 (X11; Linux x86_64)" },
    fetchImpl: async () => makeResponse({ ok: false, status: 403, body: {} }),
  });
  assertStaticReleaseIntact(res);
});

test("latest release updates macOS download links, titles, setup links, and sizes", async () => {
  const res = await runScenario({
    navigator: {
      platform: "MacIntel",
      userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
    },
    fetchImpl: async () =>
      makeResponse({
        body: completeRelease("0.2.3", { dmgSuffix: "-macos-arm64.dmg" }),
      }),
  });
  const base = RELEASE_PREFIX + "v0.2.3/";
  assert.equal(res.fetchCalls[0].url, LATEST_API);
  assert.equal(res.fetchCalls[0].opts.referrerPolicy, "no-referrer");
  for (const link of res.downloadLinks) {
    assert.equal(link.href, base + "Aorta-0.2.3-macos-arm64.dmg");
    assert.match(link.title, /0\.2\.3/);
    assert.doesNotMatch(link.title, /0\.1\.1/);
  }
  assert.equal(res.links.setupExe.href, base + "Aorta-Setup-0.2.3-x64.exe");
  assert.equal(res.links.setupZip.href, base + "Aorta-0.2.3-windows-x64.zip");
  assert.equal(res.links.setupDmg.href, base + "Aorta-0.2.3-macos-arm64.dmg");
  assert.equal(res.links.setupSource.href, base + "Aorta-0.2.3-source.zip");
  assert.equal(res.links.setupSumsWin.href, base + "SHA256SUMS.txt");
  assert.equal(res.links.setupSumsMac.href, base + "SHA256SUMS.txt");
  assert.equal(res.links.faqSums.href, base + "SHA256SUMS.txt");
  assert.equal(res.links.unrelatedLatest.href, "https://github.com/aarushvan/Aorta/releases/latest");
  assert.equal(res.links.unrelatedRepo.href, "https://github.com/aarushvan/Aorta");

  const expectedSizes = { exe: "7.00 MiB", zip: "6.00 MiB", dmg: "7.75 MiB" };
  for (const el of res.sizeEls) {
    assert.equal(el.textContent, expectedSizes[el.dataset.size]);
  }
});

test("latest release updates Windows download links and prefers unsigned DMG order", async () => {
  const res = await runScenario({
    navigator: {
      platform: "Win32",
      userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
    },
    fetchImpl: async () =>
      makeResponse({
        body: completeRelease("1.4.0", {
          dmgSuffix: "-macos-arm64-unsigned.dmg",
          extraAssets: [{ name: "Aorta-1.4.0-macos-arm64.dmg", size: 9437184 }],
        }),
      }),
  });
  const base = RELEASE_PREFIX + "v1.4.0/";
  for (const link of res.downloadLinks) {
    assert.equal(link.href, base + "Aorta-Setup-1.4.0-x64.exe");
    assert.match(link.title, /1\.4\.0/);
  }
  assert.equal(res.links.setupDmg.href, base + "Aorta-1.4.0-macos-arm64-unsigned.dmg");
});

test("incomplete release: missing required asset keeps static links and sizes", async () => {
  const required = [
    "Aorta-Setup-0.2.0-x64.exe",
    "Aorta-0.2.0-windows-x64.zip",
    "Aorta-0.2.0-macos-arm64-unsigned.dmg",
    "Aorta-0.2.0-source.zip",
    "SHA256SUMS.txt",
  ];
  for (const missing of required) {
    const body = completeRelease("0.2.0");
    body.assets = body.assets.filter((a) => a.name !== missing);
    const res = await runScenario({
      navigator: { platform: "MacIntel", userAgent: "Macintosh" },
      fetchImpl: async () => makeResponse({ body }),
    });
    assertStaticReleaseIntact(res);
    for (const link of res.downloadLinks) {
      assert.equal(link.href, STATIC_LINKS.dmg, `expected static dmg when missing ${missing}`);
    }
  }
});

test("incomplete release: zero-byte asset keeps static links and sizes", async () => {
  const body = completeRelease("0.2.0");
  body.assets.find((a) => a.name.endsWith(".zip")).size = 0;
  const res = await runScenario({
    navigator: { platform: "Win32", userAgent: "Windows NT 10.0" },
    fetchImpl: async () => makeResponse({ body }),
  });
  assertStaticReleaseIntact(res);
  for (const link of res.downloadLinks) {
    assert.equal(link.href, STATIC_LINKS.exe);
  }
});

test("incomplete release: invalid tag_name keeps static links and sizes", async () => {
  for (const tag_name of ["v0.2.0-beta.1", "0.2.0", "", null]) {
    const body = completeRelease("0.2.0");
    body.tag_name = tag_name;
    const res = await runScenario({
      navigator: { platform: "Linux x86_64", userAgent: "Linux" },
      fetchImpl: async () => makeResponse({ body }),
    });
    assertStaticReleaseIntact(res);
  }
});

test("incomplete release: missing assets array or malformed JSON keeps static links", async () => {
  const resMissing = await runScenario({
    navigator: { platform: "Linux x86_64", userAgent: "Linux" },
    fetchImpl: async () => makeResponse({ body: { tag_name: "v0.2.0" } }),
  });
  assertStaticReleaseIntact(resMissing);

  const resBadJson = await runScenario({
    navigator: { platform: "Linux x86_64", userAgent: "Linux" },
    fetchImpl: async () => makeResponse({ jsonError: new SyntaxError("Unexpected token") }),
  });
  assertStaticReleaseIntact(resBadJson);
});

const unhandled = [];
process.on("unhandledRejection", (err) => unhandled.push(err));

let failed = 0;
for (const { name, fn } of tests) {
  try {
    await fn();
  } catch (err) {
    failed += 1;
    console.error(`FAIL: ${name}`);
    console.error(`  ${err.stack || err}`);
  }
}

await flushMicrotasks();
if (unhandled.length > 0) {
  failed += unhandled.length;
  for (const err of unhandled) {
    console.error(`FAIL: unhandledRejection: ${err.stack || err}`);
  }
}

if (failed > 0) {
  console.error(`\n${failed} failure(s) out of ${tests.length} test(s).`);
  process.exit(1);
}

console.log(`OK: ${tests.length} download.js checks passed (${scriptPath}).`);
