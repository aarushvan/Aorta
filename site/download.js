/* Aorta — OS-aware download buttons.
 * Windows -> installer EXE, macOS -> unsigned DMG preview (Apple silicon, macOS 15+).
 * Other or unknown platforms keep the default "get aorta" -> #setup links.
 * Any Mac gets the DMG; Intel Macs are flagged when the browser exposes
 * User-Agent Client Hints, otherwise the note names the Apple silicon requirement.
 */
(() => {
  const ASSETS = 'https://github.com/aarushvan/Aorta/releases/download/v0.1.2/';
  const PLATFORMS = {
    windows: {
      id: 'windows',
      label: 'download for Windows',
      title: 'Aorta 0.1.2 installer for Windows 10+ x64 (unsigned preview)',
      href: ASSETS + 'Aorta-Setup-0.1.2-x64.exe',
      tab: 'tab-windows',
      note: 'detected windows · installer',
    },
    mac: {
      id: 'mac',
      label: 'download for macOS',
      title: 'Aorta 0.1.2 DMG preview for macOS 15+ on Apple silicon (ad-hoc signed, not notarized)',
      href: ASSETS + 'Aorta-0.1.2-macos-arm64-unsigned.dmg',
      tab: 'tab-mac',
      note: 'detected macos · apple silicon dmg',
    },
  };

  function detect() {
    const nav = window.navigator || {};
    const ua = String(nav.userAgent || '').toLowerCase();
    const hints = nav.userAgentData;
    const platform = String((hints && hints.platform) || nav.platform || '').toLowerCase();
    const touch = (nav.maxTouchPoints || 0) > 1;
    // iPadOS requests the desktop site as "MacIntel"; it is not a Mac download target.
    const isIPad = /ipad|iphone|ipod/.test(ua) || (platform.includes('mac') && touch);

    if (/windows|win32|win64|wow64/.test(platform) || /windows nt/.test(ua)) return PLATFORMS.windows;
    if (!isIPad && (platform.includes('mac') || /macintosh|mac os x/.test(ua))) return PLATFORMS.mac;
    return null;
  }

  const os = detect();
  const root = document.documentElement;
  const note = document.getElementById('os-note');

  if (!os) {
    root.dataset.os = 'other';
    if (note) note.textContent = 'pick windows or macos below';
    return;
  }

  root.dataset.os = os.id;

  document.querySelectorAll('[data-download]').forEach((link) => {
    link.href = os.href;
    link.target = '_blank';
    link.rel = 'noopener';
    link.title = os.title;
    const label = link.querySelector('.btn-label');
    if (label) label.textContent = os.label;
  });

  // Point the setup tabs at the detected platform without changing page scroll.
  const tab = document.getElementById(os.tab);
  if (tab && tab.getAttribute('aria-selected') !== 'true') tab.click();

  if (note) note.textContent = os.note;

  // Intel Macs cannot run the Apple-silicon preview. Chromium exposes the CPU
  // architecture through UA Client Hints; Safari and Firefox fall back to the
  // generic note above, which already names the Apple silicon requirement.
  const hints = navigator.userAgentData;
  if (os === PLATFORMS.mac && hints && typeof hints.getHighEntropyValues === 'function') {
    hints.getHighEntropyValues(['architecture']).then((values) => {
      if (values && values.architecture === 'x86' && note) {
        note.textContent = 'intel mac · needs apple silicon';
      }
    }).catch(() => {});
  }
})();

// Retain the working static release if GitHub is unreachable or a release is incomplete.
(async () => {
  try {
    const response = await fetch('https://api.github.com/repos/aarushvan/Aorta/releases/latest', {referrerPolicy: 'no-referrer'});
    if (!response.ok) return;
    const {tag_name: tag, assets} = await response.json();
    if (!/^v\d+\.\d+\.\d+$/.test(tag)) return;
    const v = tag.slice(1);
    const names = {
      exe: 'Aorta-Setup-' + v + '-x64.exe',
      zip: 'Aorta-' + v + '-windows-x64.zip',
      dmg: ['-macos-arm64-unsigned.dmg', '-macos-arm64.dmg', '-macos.dmg']
        .map(s => 'Aorta-' + v + s).find(n => assets.some(a => a.name === n)),
      source: 'Aorta-' + v + '-source.zip',
      sums: 'SHA256SUMS.txt'
    };
    const files = new Map(assets.map(a => [a.name, a.size]));
    if (!Object.values(names).every(n => files.get(n) > 0)) return;
    const prefix = 'https://github.com/aarushvan/Aorta/releases/download/';
    document.querySelectorAll('a[href^="' + prefix + '"]').forEach(link => {
      const old = link.href.split('/').pop();
      const key = old.endsWith('.exe') ? 'exe' : old.endsWith('.dmg') ? 'dmg' :
        old.endsWith('-windows-x64.zip') ? 'zip' : old.endsWith('-source.zip') ? 'source' :
        old === names.sums ? 'sums' : null;
      if (!key) return;
      link.href = prefix + tag + '/' + names[key];
      if (link.title) link.title = link.title.replace(/\b\d+\.\d+\.\d+\b/, v);
    });
    document.querySelectorAll('[data-size]').forEach(el => {
      el.textContent = (files.get(names[el.dataset.size]) / 1048576).toFixed(2) + ' MiB';
    });
  } catch { /* Offline and rate-limited visitors keep the HTML links. */ }
})();
