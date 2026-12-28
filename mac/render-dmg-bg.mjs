// Renders the branded Aorta DMG installer background used by mac/build-dmg.sh.
// Needs Node 22+ and headless Chrome, Edge or Chromium.
//   node mac/render-dmg-bg.mjs
//
// Outputs (overwrites):
//   mac/assets/dmg/background.svg     vector source, 660x400 viewBox
//   mac/assets/dmg/background.png     660x400 px,  tagged 72 dpi  (1x)
//   mac/assets/dmg/background@2x.png  1320x800 px, tagged 144 dpi (2x Retina)
//
// build-dmg.sh combines the two PNGs into .background/background.tiff with
//   tiffutil -cathidpicheck background.png background@2x.png -out background.tiff
// so Finder picks the sharp representation on Retina displays. That check relies on the pHYs
// (dpi) chunks added below; keep them if you edit this script.
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {withBrowser} from '../brand/render.mjs'
import {resolve} from 'node:path'

const here = import.meta.dirname
const outDir = resolve(here, 'assets/dmg')

// Must match DMG_WINDOW_*, DMG_ICON_SIZE and the DMG_*_POS_* constants in mac/build-dmg.sh.
const W = 660
const H = 400
const APP_SLOT = {x: 180, y: 210}
const LINK_SLOT = {x: 480, y: 210}

// Use the compact standalone mark at the small header size.
const mark = readFileSync(resolve(here, '../assets/icon/aorta-32.svg'), 'utf8')
  .replace(/<svg [^>]*>|<title>.*?<\/title>|<\/svg>/g, '').trim()

const uiFont = "-apple-system, BlinkMacSystemFont, 'SF Pro Display', 'Helvetica Neue', Arial, sans-serif"

// Studio-light canvas so Finder's icon labels ("Aorta", "Applications") always have crisp contrast,
// with a subtle radial glow, generous borderless drop zone (no tight box clipping the Applications
// folder), and a refined crimson pill arrow.
const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" role="img" aria-label="Aorta installer: drag Aorta to Applications">
  <title>Aorta installer background</title>
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#FAFBFC"/>
      <stop offset="100%" stop-color="#ECEFF4"/>
    </linearGradient>
    <radialGradient id="glow-left" cx="50%" cy="50%" r="50%">
      <stop offset="0%" stop-color="#FF3148" stop-opacity="0.11"/>
      <stop offset="70%" stop-color="#FF3148" stop-opacity="0.02"/>
      <stop offset="100%" stop-color="#FF3148" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="glow-right" cx="50%" cy="50%" r="50%">
      <stop offset="0%" stop-color="#0A84FF" stop-opacity="0.08"/>
      <stop offset="72%" stop-color="#0A84FF" stop-opacity="0.015"/>
      <stop offset="100%" stop-color="#0A84FF" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="arrow-grad" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0%" stop-color="#FF4F64"/>
      <stop offset="100%" stop-color="#D91F38"/>
    </linearGradient>
    <filter id="pill-shadow" x="-25%" y="-40%" width="150%" height="200%">
      <feDropShadow dx="0" dy="3" stdDeviation="5" flood-color="#D91F38" flood-opacity="0.22"/>
    </filter>
    <pattern id="dots" width="20" height="20" patternUnits="userSpaceOnUse">
      <circle cx="10" cy="10" r="0.9" fill="#181B20" fill-opacity="0.055"/>
    </pattern>
  </defs>

  <rect width="${W}" height="${H}" fill="url(#bg)"/>
  <rect width="${W}" height="${H}" fill="url(#dots)"/>
  <ellipse cx="${APP_SLOT.x}" cy="${APP_SLOT.y}" rx="126" ry="118" fill="url(#glow-left)"/>
  <ellipse cx="${LINK_SLOT.x}" cy="${LINK_SLOT.y}" rx="126" ry="118" fill="url(#glow-right)"/>

  <!-- Subtle top accent bar -->
  <rect x="0" y="0" width="${W}" height="3" fill="url(#arrow-grad)" opacity="0.9"/>

  <g id="header">
    <g transform="translate(271 31) scale(.135)">
      ${mark}
    </g>
    <text x="310" y="57" font-family="${uiFont}" font-size="29" font-weight="700" letter-spacing="-0.8" fill="#121418">Aorta</text>
    <text x="330" y="88" text-anchor="middle" font-family="${uiFont}" font-size="14" font-weight="500" fill="#525866">Drag Aorta into Applications to install</text>
  </g>

  <!-- Generous soft drop target behind Applications; no tight frame cutting off the folder/alias -->
  <g id="drop-zone">
    <rect x="${LINK_SLOT.x - 78}" y="${LINK_SLOT.y - 74}" width="156" height="142" rx="30"
          fill="#FFFFFF" fill-opacity="0.72" stroke="#C5CBD6" stroke-width="1.5" stroke-dasharray="5 5"/>
  </g>

  <!-- Sleek pill drag arrow centred between icons -->
  <g id="arrow" filter="url(#pill-shadow)">
    <rect x="292" y="${APP_SLOT.y - 16}" width="76" height="32" rx="16" fill="url(#arrow-grad)"/>
    <path d="M317 ${APP_SLOT.y}h26 M335 ${APP_SLOT.y - 7}l8 7-8 7"
          fill="none" stroke="#FFFFFF" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>
  </g>

  <!-- Footer kept well above Finder's bottom edge / optional path bar -->
  <text x="330" y="336" text-anchor="middle" font-family="${uiFont}" font-size="11.5" font-weight="500" letter-spacing="0.3" fill="#636A78">macOS 15 or later  ·  Apple silicon</text>
</svg>
`

// --- PNG helpers ---------------------------------------------------------------------------------

function crc32(buf) {
  let crc = 0xffffffff
  for (let n = 0; n < buf.length; n++) {
    let c = (crc ^ buf[n]) & 0xff
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    crc = (crc >>> 8) ^ c
  }
  return (crc ^ 0xffffffff) >>> 0
}

function readChunks(png) {
  const chunks = []
  for (let off = 8; off < png.length;) {
    const len = png.readUInt32BE(off)
    chunks.push({type: png.toString('ascii', off + 4, off + 8), start: off, end: off + 12 + len, data: png.subarray(off + 8, off + 8 + len)})
    off += 12 + len
  }
  return chunks
}

// Tags the PNG with a physical pixel density (pHYs chunk, pixels per metre) and strips any existing
// pHYs chunk so the file is deterministic. tiffutil -cathidpicheck reads this to pair 1x and 2x.
function tagPngDpi(png, dpi, expectW, expectH) {
  const chunks = readChunks(png)
  const ihdr = chunks.find(c => c.type === 'IHDR')
  const width = ihdr.data.readUInt32BE(0), height = ihdr.data.readUInt32BE(4)
  if (width !== expectW || height !== expectH) throw Error(`rendered ${width}x${height}, expected ${expectW}x${expectH}`)
  const ppm = Math.round(dpi / 0.0254)
  const phys = Buffer.alloc(21)
  phys.writeUInt32BE(9, 0)
  phys.write('pHYs', 4, 'ascii')
  phys.writeUInt32BE(ppm, 8)
  phys.writeUInt32BE(ppm, 12)
  phys.writeUInt8(1, 16) // unit: metre
  phys.writeUInt32BE(crc32(phys.subarray(4, 17)), 17)
  const parts = [png.subarray(0, 8)]
  let inserted = false
  for (const chunk of chunks) {
    if (chunk.type === 'pHYs') continue
    if (chunk.type === 'IDAT' && !inserted) { parts.push(phys); inserted = true }
    parts.push(png.subarray(chunk.start, chunk.end))
  }
  return Buffer.concat(parts)
}

// --- Render --------------------------------------------------------------------------------------

const [png1x, png2x] = await withBrowser(async ({raster}) => {
  async function render(scale, dpi) {
    const width = W * scale
    const height = H * scale
    const {png} = await raster(svg, width, height)
    return tagPngDpi(png, dpi, width, height)
  }
  return [await render(1, 72), await render(2, 144)]
})

mkdirSync(outDir, {recursive: true})
writeFileSync(resolve(outDir, 'background.svg'), svg)
writeFileSync(resolve(outDir, 'background.png'), png1x)
writeFileSync(resolve(outDir, 'background@2x.png'), png2x)

const ppM = dpi => Math.round(dpi / 0.0254)
console.log(`Wrote mac/assets/dmg/background.svg (${W}x${H} viewBox)`)
console.log(`Wrote mac/assets/dmg/background.png (${W}x${H} px, ${ppM(72)} px/m = 72 dpi)`)
console.log(`Wrote mac/assets/dmg/background@2x.png (${W * 2}x${H * 2} px, ${ppM(144)} px/m = 144 dpi)`)
console.log('mac/build-dmg.sh combines them at build time: tiffutil -cathidpicheck background.png background@2x.png -out background.tiff')
