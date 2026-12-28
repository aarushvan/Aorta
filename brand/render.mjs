// Regenerate the packaged icons with Node 22+ and headless Chrome, Edge or Chromium.
import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { existsSync } from 'node:fs'
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { setTimeout as delay } from 'node:timers/promises'

function browserExecutable() {
  const mac = ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
    '/Applications/Chromium.app/Contents/MacOS/Chromium']
  const windows = [process.env.LOCALAPPDATA, process.env.ProgramFiles,
    process.env['ProgramFiles(x86)']].filter(Boolean).flatMap(dir => [
    join(dir, 'Google/Chrome/Application/chrome.exe'),
    join(dir, 'Microsoft/Edge/Application/msedge.exe'),
  ])
  const linux = ['/usr/bin/google-chrome', '/usr/bin/microsoft-edge', '/usr/bin/chromium',
    '/usr/bin/chromium-browser']
  const candidates = {darwin: mac, win32: windows, linux}
  const chrome = [process.env.CHROME_PATH, ...candidates[process.platform] ?? []]
    .find(candidate => candidate && existsSync(candidate))
  if (!chrome) throw Error('Chrome, Edge or Chromium not found. Set CHROME_PATH.')
  return chrome
}

export async function withBrowser(use) {
  const chrome = browserExecutable()
  const profile = await mkdtemp(join(tmpdir(), 'aorta-chrome-'))
  const child = spawn(chrome, [
    '--headless', '--no-first-run', '--no-default-browser-check', '--disable-background-networking',
    '--remote-debugging-port=0', `--user-data-dir=${profile}`, 'about:blank',
  ], {stdio: 'ignore', windowsHide: true})
  let socket
  let startupError
  child.on('error', error => { startupError = error })
  const exited = new Promise(resolve => child.once('close', resolve))
  try {
    const portFile = join(profile, 'DevToolsActivePort')
    for (let attempt = 0; !existsSync(portFile); attempt++) {
      if (startupError) throw startupError
      if (child.exitCode !== null || attempt === 200) throw Error('Headless browser did not start DevTools.')
      await delay(50)
    }
    const [port] = (await readFile(portFile, 'utf8')).split('\n')
    const response = await fetch(`http://127.0.0.1:${port}/json/list`, {signal: AbortSignal.timeout(5000)})
    const page = (await response.json()).find(target => target.type === 'page')
    socket = new WebSocket(page.webSocketDebuggerUrl)
    await new Promise((resolve, reject) => {
      socket.addEventListener('open', resolve, {once: true})
      socket.addEventListener('error', () => reject(Error('Could not connect to Chrome DevTools.')), {once: true})
    })

    let requestId = 0
    async function evaluate(expression) {
      return await new Promise((resolve, reject) => {
        const id = ++requestId
        const timeout = setTimeout(() => finish(Error('Chrome did not finish rendering.')), 20000)
        function finish(error, value) {
          clearTimeout(timeout)
          socket.removeEventListener('message', onMessage)
          socket.removeEventListener('close', onClose)
          if (error) reject(error)
          else resolve(value)
        }
        function onMessage({data}) {
          const reply = JSON.parse(data)
          if (reply.id !== id) return
          const reason = reply.error?.message ?? reply.result.exceptionDetails?.exception?.description
          finish(reason ? Error(reason) : null, reply.result?.result?.value)
        }
        function onClose() {
          finish(Error('Chrome closed while rendering.'))
        }
        socket.addEventListener('message', onMessage)
        socket.addEventListener('close', onClose)
        socket.send(JSON.stringify({id, method: 'Runtime.evaluate',
          params: {expression, awaitPromise: true, returnByValue: true}}))
      })
    }

    return await use({
      async raster(svg, width, height, {transparent = false, opaque = false, rgba = false} = {}) {
        const result = await evaluate(`(async () => {
          const svg = ${JSON.stringify(svg)};
          const root = new DOMParser().parseFromString(svg, 'image/svg+xml').documentElement;
          if (root.localName !== 'svg' || !root.getAttribute('viewBox')) throw Error('Invalid SVG');
          root.setAttribute('width', ${width});
          root.setAttribute('height', ${height});
          const img = new Image();
          img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(root.outerHTML);
          await img.decode();
          const canvas = document.createElement('canvas');
          canvas.width = ${width};
          canvas.height = ${height};
          const ctx = canvas.getContext('2d');
          ctx.drawImage(img, 0, 0);
          const pixels = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
          let visible = 0, clear = 0, solid = 0;
          for (let i = 3; i < pixels.length; i += 4) {
            if (pixels[i]) visible++;
            else clear++;
            if (pixels[i] === 255) solid++;
          }
          return {png: canvas.toDataURL().split(',')[1], visible, clear, solid,
            pixels: ${rgba} ? Array.from(pixels) : null};
        })()`)
        assert(result.visible, 'Empty SVG raster')
        if (transparent) assert(result.clear, 'Expected transparent pixels')
        if (opaque) assert.equal(result.solid, width * height, 'Expected a fully opaque raster')
        const png = Buffer.from(result.png, 'base64')
        assert.equal(png.subarray(0, 8).toString('hex'), '89504e470d0a1a0a')
        assert.equal(png.readUInt32BE(16), width)
        assert.equal(png.readUInt32BE(20), height)
        return {png, pixels: result.pixels}
      },
    })
  } finally {
    socket?.close()
    if (child.exitCode === null) child.kill()
    await exited
    await rm(profile, {recursive: true, force: true, maxRetries: 10, retryDelay: 100})
  }
}

const icoSizes = [16, 24, 32, 48, 64, 128, 256]
const pngSizes = [16, 24, 32, 48, 64, 128, 256, 512, 1024]
const iconsetSizes = [16, 32, 128, 256, 512]

function makeIco(rasters) {
  const directory = Buffer.alloc(6 + icoSizes.length * 16)
  directory.writeUInt16LE(1, 2)
  directory.writeUInt16LE(icoSizes.length, 4)
  let offset = directory.length
  const entries = icoSizes.map((size, i) => {
    const png = rasters.get(size).png
    const entry = 6 + i * 16
    directory[entry] = directory[entry + 1] = size === 256 ? 0 : size
    directory.writeUInt16LE(1, entry + 4)
    directory.writeUInt16LE(32, entry + 6)
    directory.writeUInt32LE(png.length, entry + 8)
    directory.writeUInt32LE(offset, entry + 12)
    offset += png.length
    return png
  })
  return Buffer.concat([directory, ...entries])
}

export function replaceFramePixels(source, rows) {
  const expected = /^(?: {8}(?:(?:0|[1-9]\d{0,2}), ){63}(?:0|[1-9]\d{0,2}),\r?\n){16}$/
  assert(expected.test(rows), 'Frame must have 16 rows of 64 RGBA bytes')
  assert(rows.match(/\d+/g).every(value => Number(value) <= 255), 'Frame byte exceeds 255')
  assert(/\bfn frame_mark\(\) -> \[u8; 1024\] \{/.test(source), 'Missing frame_mark signature')
  const array = /(\r?\n {4}\[\r?\n)((?: {8}[\d, ]+\r?\n){16})( {4}\])/
  assert(array.test(source), 'Unexpected frame_mark array layout')
  return source.replace(array, (_, open, oldRows, close) =>
    open + rows.replace(/\r?\n/g, oldRows.includes('\r\n') ? '\r\n' : '\n') + close)
}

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

function iconSvg(contents, size = 256) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" width="${size}" height="${size}" role="img" aria-label="Aorta">
  <title>Aorta</title>
  ${contents}
</svg>
`
}

function monoMark(mark) {
  const blades = [...mark.matchAll(/<path id="arch-(?:left|right)" d="([^"]+)"/g)]
  assert.equal(blades.length, 2, 'Expected the two primary blade outlines')
  return iconSvg(blades.map(([, d]) => `<path d="${d}" fill="currentColor"/>`).join('\n  '))
}

// The straight sections join each two-cubic corner tangentially. The safe area is 832 px on a 1024 px canvas.
const squircle = 'M86 24H170C194 24 206 27 217.5 38.5S232 62 232 86V170C232 194 229 206 217.5 217.5S194 232 170 232H86C62 232 50 229 38.5 217.5S24 194 24 170V86C24 62 27 50 38.5 38.5S62 24 86 24Z'

function appTile(mark, {square = false, compact = false} = {}) {
  // Snap the compact baseline to row 14 on Windows and row 13 on macOS at 16 px.
  // Centre the crown horizontally and lift the full-size mark to offset its broad feet.
  const position = square
    ? (compact ? 'translate(132 128)' : 'translate(129.875 122) scale(.9375)')
    : (compact ? 'translate(131.36 127.36) scale(.84)' : 'translate(129.5 122) scale(.75)')
  const face = `<linearGradient id="tile-ink" x1="128" y1="24" x2="128" y2="232" gradientUnits="userSpaceOnUse">
      <stop stop-color="#1B1C20"/>
      <stop offset=".5" stop-color="#0E0F12"/>
      <stop offset="1" stop-color="#08090B"/>
    </linearGradient>`
  const art = `<g transform="${position} translate(-128 -128)">
    ${svgContents(mark)}
  </g>`
  if (square) return iconSvg(`<defs>
    ${face}
  </defs>
  <rect width="256" height="256" fill="url(#tile-ink)"/>
  ${art}`)

  return iconSvg(`<defs>
    ${face}
    <linearGradient id="tile-edge" x1="100" y1="24" x2="156" y2="232" gradientUnits="userSpaceOnUse">
      <stop stop-color="#FFFFFF" stop-opacity=".34"/>
      <stop offset=".23" stop-color="#FFFFFF" stop-opacity=".12"/>
      <stop offset=".76" stop-color="#FFFFFF" stop-opacity=".055"/>
      <stop offset="1" stop-color="#FFFFFF" stop-opacity=".17"/>
    </linearGradient>
    <clipPath id="tile-mask"><path d="${squircle}"/></clipPath>${compact ? '' : `
    <filter id="tile-shadow" x="-10%" y="-10%" width="120%" height="125%" color-interpolation-filters="sRGB">
      <feGaussianBlur stdDeviation="2.5"/>
    </filter>`}
  </defs>${compact ? '' : `
  <path d="${squircle}" transform="translate(0 3)" fill="#030407" opacity=".32" filter="url(#tile-shadow)"/>`}
  <g clip-path="url(#tile-mask)">
    <rect width="256" height="256" fill="url(#tile-ink)"/>
    <path d="${squircle}" fill="none" stroke="url(#tile-edge)" stroke-width="${compact ? 5 : 1.6}"/>
  </g>
  ${art}`)
}

function banner(mark) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2000 800" role="img" aria-label="Aorta. Native code editor written in Blood. Windows x64 · Apple silicon macOS">
  <rect width="2000" height="800" fill="#0B0C0E"/>
  <g transform="translate(208 117) scale(2.22)">
    ${svgContents(mark)}
  </g>
  <g transform="translate(852 198) scale(1.63)" fill="#FAFAFA" fill-rule="evenodd">
    ${wordmark}
  </g>
  <g font-family="Helvetica Neue, Helvetica, Arial, sans-serif">
    <text x="855" y="522" fill="#E7E8EA" font-size="57" letter-spacing="-1.2">Native code editor written in Blood</text>
    <text x="855" y="600" fill="#AAAEB4" font-size="42" letter-spacing="-.45">Windows x64 · Apple silicon macOS</text>
  </g>
</svg>
`
}

async function makeIcns(rasters) {
  const work = await mkdtemp(join(tmpdir(), 'aorta-icns-'))
  try {
    const iconset = join(work, 'AppIcon.iconset')
    const icns = join(work, 'AppIcon.icns')
    await mkdir(iconset)
    for (const size of iconsetSizes) {
      await writeFile(join(iconset, `icon_${size}x${size}.png`), rasters.get(size).png)
      await writeFile(join(iconset, `icon_${size}x${size}@2x.png`), rasters.get(2 * size).png)
    }
    execFileSync('iconutil', ['-c', 'icns', iconset, '-o', icns], {stdio: 'inherit'})
    return await readFile(icns)
  } finally {
    await rm(work, {recursive: true, force: true})
  }
}

export async function renderBrand(root, {pixelsFile = 'brand/frame_mark_pixels.txt'} = {}) {
  const out = name => join(root, name)
  const [mark, small] = await Promise.all(['brand/aorta.svg', 'brand/aorta-small.svg']
    .map(name => readFile(out(name), 'utf8')))
  const mono = monoMark(mark)
  const tile = appTile(mark)
  const square = appTile(mark, {square: true})
  const compactTile = appTile(small, {compact: true})
  const compactSquare = appTile(small, {square: true, compact: true})
  const svgs = [
    ['brand/aorta-mono.svg', mono], ['brand/aorta-mark-mono.svg', mono],
    ['brand/aorta-square.svg', square], ['assets/icon/aorta-app.svg', tile],
  ]
  for (const size of [16, 20, 24, 32, 48]) svgs.push([`assets/icon/aorta-${size}.svg`, iconSvg(svgContents(small), size)])

  const outputs = await withBrowser(async ({raster}) => {
    const marks = new Map()
    for (const size of pngSizes) {
      marks.set(size, await raster(size <= 48 ? small : mark, size, size, {transparent: true, rgba: size === 16}))
    }
    const windows = new Map()
    for (const size of icoSizes) {
      windows.set(size, await raster(size <= 32 ? compactSquare : square, size, size, {opaque: true}))
    }
    const mac = new Map()
    const macSizes = process.platform === 'darwin'
      ? new Set(iconsetSizes.flatMap(size => [size, 2 * size]))
      : [1024]
    for (const size of macSizes) {
      mac.set(size, await raster(size <= 32 ? compactTile : tile, size, size, {transparent: true}))
    }
    const ico = makeIco(windows)
    const header = (await raster(banner(mark), 2000, 800, {opaque: true})).png
    const pixels = marks.get(16).pixels
    assert.equal(pixels.length, 1024)
    const rows = Array.from({length: 16}, (_, i) => `        ${pixels.slice(i * 64, i * 64 + 64).join(', ')},\n`).join('')
    const files = [...svgs,
      ...pngSizes.map(size => [`brand/aorta-${size}.png`, marks.get(size).png]),
      ['brand/aorta.ico', ico], ['assets/aorta.ico', ico], ['brand/aorta-banner.png', header],
      ['mac/assets/AppIcon.png', mac.get(1024).png], [pixelsFile, rows]]
    if (process.platform === 'darwin') files.push(['mac/assets/AppIcon.icns', await makeIcns(mac)])
    return files
  })
  for (const [name, data] of outputs) await writeFile(out(name), data)
  console.log(`Wrote ${outputs.length} files. ICO sizes: ${icoSizes.join(', ')}.`)
  if (process.platform !== 'darwin') console.log('Regenerate AppIcon.icns on macOS with iconutil.')
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await renderBrand(join(import.meta.dirname, '..'))
}
