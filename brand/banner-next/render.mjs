// Rebuild the Aorta README banner with the same headless-browser pipeline as brand/render.mjs.
// Usage: node brand/banner-next/render.mjs [--proofs <dir>]
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { withBrowser } from '../render.mjs'

const HERE = dirname(fileURLToPath(import.meta.url))
const BRAND = resolve(HERE, '..')
const WIDTH = 2000
const HEIGHT = 800
const QUALITY = 92
const PREVIEW = 'banner-next.jpg'
const SOURCE = 'banner-next.svg'

// The Aorta wordmark outlines, unchanged from brand/render.mjs.
const wordmark = `
  <path d="M0 140 56 0H83L140 140H109L98 111H41L30 140ZM51 85H88L69 35Z"/>
  <path transform="translate(-10 0)" d="M202 35C235 35 258 57 258 89S235 143 202 143 146 121 146 89 169 35 202 35ZM202 61C185 61 175 73 175 89S185 117 202 117 229 105 229 89 219 61 202 61Z"/>
  <path transform="translate(-13 0)" d="M276 140V38H304V53C314 40 328 35 345 36V65C322 63 305 72 305 94V140Z"/>
  <path transform="translate(-9 0)" d="M371 38V13H400V38H431V63H400V101C400 115 411 121 430 113V138C397 151 371 138 371 109V63H354V38Z"/>
  <path transform="translate(-14 0)" d="M473 70 454 54C465 42 481 35 502 35 532 35 548 50 548 76V140H521V128C514 137 503 143 487 143 464 143 450 132 450 112 450 92 466 81 494 81H520V77C520 65 513 59 500 59 489 59 480 63 473 70ZM520 101H496C484 101 477 104 477 111 477 118 483 122 494 122 508 122 520 115 520 105Z"/>
`

function svgContents(svg) {
  return svg.slice(svg.indexOf('>') + 1, svg.lastIndexOf('</svg>'))
    .replace(/<title>[^<]*<\/title>\s*/, '').trim()
}

export async function bannerSvg() {
  const mark = await readFile(join(BRAND, 'aorta.svg'), 'utf8')
  const art = svgContents(mark)
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${WIDTH}" height="${HEIGHT}" viewBox="0 0 ${WIDTH} ${HEIGHT}" role="img" aria-label="Aorta. Native code editor written in Blood. Linux, Windows, macOS.">
  <title>Aorta — Native code editor written in Blood. Linux, Windows, macOS.</title>
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop stop-color="#0C0D10"/>
      <stop offset=".52" stop-color="#0B0C0E"/>
      <stop offset="1" stop-color="#0F0B0D"/>
    </linearGradient>
    <radialGradient id="mark-halo" cx="0" cy="0" r="1" gradientUnits="userSpaceOnUse" gradientTransform="translate(438 412) scale(470 390)">
      <stop stop-color="#EB1C3B" stop-opacity=".22"/>
      <stop offset=".55" stop-color="#C91330" stop-opacity=".07"/>
      <stop offset="1" stop-color="#C91330" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="divider" x1="0" y1="0" x2="0" y2="1">
      <stop stop-color="#FF3148" stop-opacity="0"/>
      <stop offset=".18" stop-color="#FF3148" stop-opacity=".55"/>
      <stop offset=".82" stop-color="#FF3148" stop-opacity=".32"/>
      <stop offset="1" stop-color="#FF3148" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="rule" x1="0" y1="0" x2="1" y2="0">
      <stop stop-color="#FF3148"/>
      <stop offset=".12" stop-color="#FF3148"/>
      <stop offset=".32" stop-color="#33272B"/>
      <stop offset="1" stop-color="#221D20"/>
    </linearGradient>
  </defs>

  <rect width="${WIDTH}" height="${HEIGHT}" fill="url(#bg)"/>

  <!-- Cropped brand arch at the right edge; low-opacity texture, never behind body-size copy. -->
  <g transform="translate(1452 -128) scale(3.85)" opacity=".035">
    ${art}
  </g>

  <!-- Warm arterial glow anchors the real mark on the left. -->
  <rect width="${WIDTH}" height="${HEIGHT}" fill="url(#mark-halo)"/>

  <g transform="translate(110 105) scale(2.6)">
    ${art}
  </g>

  <line x1="778" y1="142" x2="778" y2="658" stroke="url(#divider)" stroke-width="2"/>

  <g transform="translate(842 92) scale(1.92)" fill="#FAFAFA" fill-rule="evenodd">
    ${wordmark}
  </g>

  <g font-family="'Helvetica Neue', Helvetica, Arial, sans-serif">
    <text x="838" y="484" fill="#F5F5F3" font-size="102" font-weight="500" letter-spacing="-2.6">Native code editor</text>
    <text x="838" y="592" fill="#F5F5F3" font-size="102" font-weight="500" letter-spacing="-2.6">written in <tspan fill="#FF4A59">Blood</tspan></text>

    <rect x="842" y="639" width="1052" height="2" fill="url(#rule)"/>
    <text x="842" y="719" fill="#D2D4D8" font-size="63" font-weight="500" letter-spacing=".2">Linux<tspan fill="#FF4A59" dx="16" dy="-2">·</tspan><tspan dx="16" dy="2">Windows</tspan><tspan fill="#FF4A59" dx="16" dy="-2">·</tspan><tspan dx="16" dy="2">macOS</tspan></text>
  </g>
</svg>
`
}

async function main() {
  const args = process.argv.slice(2)
  const proofIndex = args.indexOf('--proofs')
  const proofDir = proofIndex >= 0 ? resolve(args[proofIndex + 1] ?? '') : null
  const svg = await bannerSvg()

  await withBrowser(async ({raster}) => {
    const full = await raster(svg, WIDTH, HEIGHT, {opaque: true})
    assert.equal(full.png.subarray(0, 8).toString('hex'), '89504e470d0a1a0a', 'Expected a PNG raster')
    assert.equal(full.png.readUInt32BE(16), WIDTH)
    assert.equal(full.png.readUInt32BE(20), HEIGHT)

    // The PNG is only an intermediate: export the JPEG with sips and drop the raster.
    const work = await mkdtemp(join(tmpdir(), 'aorta-banner-next-'))
    const rasterPng = join(work, 'banner-next.png')
    const previewPath = join(HERE, PREVIEW)
    try {
      await writeFile(rasterPng, full.png)
      try {
        execFileSync('sips', ['-s', 'format', 'jpeg', '-s', 'formatOptions', String(QUALITY), rasterPng, '--out', previewPath], {stdio: ['ignore', 'ignore', 'pipe']})
      } catch (error) {
        throw new Error(`sips JPEG export failed (macOS sips is required): ${error.message}`)
      }
    } finally {
      await rm(work, {recursive: true, force: true})
    }

    const jpeg = await readFile(previewPath)
    assert.equal(jpeg.subarray(0, 3).toString('hex'), 'ffd8ff', 'Expected a JPEG preview from sips')
    const info = execFileSync('sips', ['-g', 'pixelWidth', '-g', 'pixelHeight', previewPath], {encoding: 'utf8'})
    assert.match(info, new RegExp(`pixelWidth: ${WIDTH}\\b`), 'Expected banner width from sips')
    assert.match(info, new RegExp(`pixelHeight: ${HEIGHT}\\b`), 'Expected banner height from sips')

    await writeFile(join(HERE, SOURCE), svg)
    console.log(`Wrote ${join('brand/banner-next', SOURCE)} and ${join('brand/banner-next', PREVIEW)} (${WIDTH}×${HEIGHT}, sips JPEG quality ${QUALITY}).`)

    if (proofDir) {
      await mkdir(proofDir, {recursive: true})
      for (const [name, width] of [['proof-mobile-360', 360], ['proof-tablet-720', 720]]) {
        const height = Math.round(width * HEIGHT / WIDTH)
        const proof = await raster(svg, width, height, {opaque: true})
        await writeFile(join(proofDir, `${name}.png`), proof.png)
      }
      console.log(`Wrote optional readability proofs to ${proofDir}.`)
    }
  })
}

if (process.argv[1] && fileURLToPath(import.meta.url) === resolve(process.argv[1])) await main()
