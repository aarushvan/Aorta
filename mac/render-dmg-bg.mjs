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
const SLOT_SIZE = 132

// Use the compact standalone mark at the small header size.
const mark = readFileSync(resolve(here, '../assets/icon/aorta-32.svg'), 'utf8')
  .replace(/<svg [^>]*>|<title>.*?<\/title>|<\/svg>/g, '').trim()

const uiFont = "-apple-system, BlinkMacSystemFont, 'Segoe UI', 'Helvetica Neue', Arial, sans-serif"
const slotX = (slot) => slot.x - SLOT_SIZE / 2
const slotY = (slot) => slot.y - SLOT_SIZE / 2

const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" role="img" aria-label="Aorta installer: drag Aorta to Applications">
  <title>Aorta installer background</title>
  <rect width="${W}" height="${H}" fill="#101114"/>
  <g id="header">
    <g transform="translate(269 27) scale(.14)">
      ${mark}
    </g>
    <text x="311" y="55" font-family="${uiFont}" font-size="30" font-weight="700" letter-spacing="-1" fill="#FAFAFA">Aorta</text>
    <text x="330" y="87" text-anchor="middle" font-family="${uiFont}" font-size="15" fill="#C6C8CE">Drag Aorta to Applications to install</text>
  </g>

  <g id="drop-zones" fill="#17181C" stroke="#36373D" stroke-width="1">
    <rect x="${slotX(APP_SLOT)}" y="${slotY(APP_SLOT)}" width="${SLOT_SIZE}" height="${SLOT_SIZE}" rx="30"/>
    <rect x="${slotX(LINK_SLOT)}" y="${slotY(LINK_SLOT)}" width="${SLOT_SIZE}" height="${SLOT_SIZE}" rx="30"/>
  </g>

  <!-- Drag arrow from the app slot to the Applications slot, centred on y=${APP_SLOT.y} -->
  <path d="M281 ${APP_SLOT.y}H379 M365 ${APP_SLOT.y - 14}l14 14-14 14"
        fill="none" stroke="#FF3148" stroke-width="3" stroke-linejoin="round"/>

  <!-- Footer: kept above y=340 so the Finder title-bar crop (and even an optional path bar) can never clip it -->
  <text x="330" y="334" text-anchor="middle" font-family="${uiFont}" font-size="12" font-weight="500" letter-spacing="0.5" fill="#999DA5">macOS 15 or later  ·  Apple silicon</text>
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
