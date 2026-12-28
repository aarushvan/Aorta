(() => {
  const canvas = document.getElementById('pulse');
  const screen = canvas?.getContext('2d');
  if (!screen) return;

  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const plate = document.createElement('canvas');
  const ink = plate.getContext('2d');
  const { sin, cos, PI, exp } = Math;
  const blades = [
    new Path2D('M24 224 116 40Q126 20 136 40L154 76 80 224Z'),
    new Path2D('M164 96 228 224H172L152 184Q144 168 130 180L116 192Z')
  ];
  const tracks = [];
  let scale, seed, frame, last = 0, time = 0, visible = true;

  // Repeat the same print when resizing or moving between displays.
  function random() {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 4294967296;
  }

  function dot(x, y, r) {
    ink.beginPath();
    ink.arc(x, y, r, 0, PI * 2);
    ink.fill();
  }

  function line(points, width, color) {
    ink.beginPath();
    for (const [x, y] of points) ink.lineTo(x, y);
    ink.lineWidth = width;
    ink.strokeStyle = color;
    ink.stroke();
  }

  function halo(x, y, radius, alpha) {
    const glow = ink.createRadialGradient(x, y, 0, x, y, radius);
    glow.addColorStop(0, `rgba(255,27,5,${alpha})`);
    glow.addColorStop(1, 'rgba(255,10,0,0)');
    ink.fillStyle = glow;
    ink.fillRect(x - radius, y - radius, radius * 2, radius * 2);
  }

  // Fine filaments fan out behind each leg. Save sampled positions for the
  // moving highlights so animation doesn't have to rebuild the flow field.
  function plume(right) {
    const edge = canvas.width / (2 * scale);
    const fade = ink.createLinearGradient(126 + (right ? edge : -edge), 0, 126, 0);
    fade.addColorStop(0, 'rgba(235,16,0,0)');
    fade.addColorStop(.32, '#dc1305');
    fade.addColorStop(.74, '#ff3115');
    fade.addColorStop(1, '#ff1304');
    ink.fillStyle = fade;
    for (let i = 0; i < 155; i++) {
      const u = random() - .5;
      const w = random() - .5;
      const loose = i % 5 === 0;
      const points = [];
      for (let j = 0; j <= 120; j++) {
        const t = j / 120;
        const x = (right ? 173 : 78) + (right ? 1 : -1) * (edge - 43) * t;
        const y = (right ? 127 : 146) + 43 * sin(t * 4.5) +
          22 * t + 44 * u * cos(5 * t + (right ? .3 : 0)) +
          (loose ? 53 : 9) * w * sin(7 * t) +
          (right ? -36 : 18) * t * t + 4 * sin(t * 11 + u * 3);
        points.push([x, y]);
        if (random() < .22) {
          const spray = random() ** 4 * 36;
          ink.globalAlpha = random() * .92;
          dot(x + random(), y + spray * (random() - .5), .1 + random() ** 3 * .62);
        }
      }
      ink.globalAlpha = loose ? .13 : .08 + random() ** 4 * .39;
      line(points, .13 + random() * .25, fade);
      if (i % 3 === 0) tracks.push({ points, right, edge, phase: random(), speed: .12 + .11 * random() });
    }
    ink.globalAlpha = 1;
  }

  // u runs across the width of a blade. The wave has fixed nodes at both
  // edges, letting the strands twist without bending the silhouette.
  function strand(right, u, y) {
    const phase = y * .052 + (right ? -1.2 : .15);
    const twist = sin(PI * u) * (.216 * sin(phase) + .057 * sin(phase * 1.8 + 4 * u));
    const x = 24 + (224 - y) * .5 + 56 * (u + twist);
    return right ? 252 - x : x;
  }

  function light(right, u, y) {
    const crest = .4 + .28 * cos(y * .038 + (right ? 2 : 0));
    return .16 + .76 * exp(-32 * (u - crest) ** 2) +
      .34 * exp(-100 * (u - .9) ** 2) + .27 * exp(-250 * u * u);
  }

  function blade(right) {
    const mask = blades[+right];
    const top = right ? 96 : 30;
    ink.save();
    ink.clip(mask);
    ink.fillStyle = '#430400';
    ink.fill(mask);
    ink.globalCompositeOperation = 'lighter';

    for (let i = 0; i < 190; i++) {
      const u = i / 189 * (right ? 1.75 : 1);
      const points = [];
      const width = .18 + random() ** 2 * .72;
      const bright = .25 + random() * .75;
      for (let y = top; y <= 224; y += 2) {
        const x = strand(right, u, y);
        points.push([x, y]);
        if (y === top) continue;
        const power = light(right, u, y) * bright;
        ink.globalAlpha = power * .56;
        line(points.slice(-2), width, '#ff2107');
      }
      if (i % 9 === 0) {
        ink.globalAlpha = .28 + .4 * random();
        line(points, .24, '#ff411e');
      }
      if (i % 2 === 0) {
        tracks.push({ points, right, mask, speed: .17 + random() * .19, phase: random() });
      }
    }

    // A second, coarser screen of beads follows the warp in the filaments.
    ink.fillStyle = '#ff4c29';
    for (let i = 0; i < (right ? 55 : 32); i++) {
      const u = i / 32;
      for (let y = top + i % 2; y < 224; y += 2) {
        const power = light(right, u, y);
        ink.globalAlpha = .42 + random() * .56;
        dot(strand(right, u, y), y, .13 + .7 * power);
      }
    }
    ink.restore();

    ink.strokeStyle = '#ff3319';
    ink.lineWidth = .45;
    ink.stroke(mask);
    ink.fillStyle = '#ff3617';
    for (let i = 0; i < 4600; i++) {
      const y = top + random() * (224 - top);
      const u = random() < .5 ? 0 : 1;
      const x = strand(right, u, y) + (random() - .5) * (3 + 88 * random() ** 5);
      const inside = new DOMPoint(x, y).matrixTransform(ink.getTransform());
      if (ink.isPointInPath(mask, inside.x, inside.y)) continue;
      ink.globalAlpha = random() ** 2 * .72;
      dot(x, y, .12 + random() ** 4 * .58);
    }
    ink.globalAlpha = 1;
  }

  function draw() {
    screen.setTransform(1, 0, 0, 1, 0, 0);
    screen.clearRect(0, 0, canvas.width, canvas.height);
    screen.drawImage(plate, 0, 0);
    screen.setTransform(ink.getTransform());
    screen.globalCompositeOperation = 'lighter';
    for (const mask of [null, ...blades]) {
      screen.save();
      if (mask) screen.clip(mask);
      for (const track of tracks) {
        if ((track.mask || null) !== mask) continue;
        const { points, phase, speed, right } = track;
        const t = (phase + time * speed) % 1;
        const index = (right ? t : 1 - t) * (points.length - 1);
        const i = Math.floor(index);
        const [x, y] = points[i];
        const [nx, ny] = points[i + 1] || points[i];
        const f = index - i;
        screen.globalAlpha = Math.min(1, 8 * t, 8 * (1 - t));
        screen.fillStyle = mask ? '#ff7142' : '#ff2a0d';
        screen.beginPath();
        screen.arc(x + (nx - x) * f, y + (ny - y) * f, .23 + phase * .55, 0, 2 * PI);
        screen.fill();
      }
      screen.restore();
    }
    screen.globalCompositeOperation = 'source-over';
  }

  function resize() {
    const { width, height } = canvas.getBoundingClientRect();
    if (!width || !height) return;
    const ratio = Math.min(devicePixelRatio, 2, 1536 / Math.max(width, height));
    const w = Math.round(width * ratio), h = Math.round(height * ratio);
    if (plate.width === w && plate.height === h && scale) return;
    canvas.width = plate.width = w;
    canvas.height = plate.height = h;
    scale = Math.min(w, h) / 292;
    ink.setTransform(scale, 0, 0, scale, w / 2 - scale * 126, h / 2 - scale * 127);
    seed = 4722;
    tracks.length = 0;
    halo(86, 139, 95, .14);
    halo(166, 158, 91, .11);
    plume(false);
    plume(true);
    blade(false);
    blade(true);
    draw();
  }

  function tick(now) {
    if (now - last >= 1000 / 30 - 1) {
      time += Math.min(64, now - last) / 1000;
      last = now;
      draw();
    }
    frame = requestAnimationFrame(tick);
  }

  function playback() {
    cancelAnimationFrame(frame);
    if (visible && !still.matches && !document.hidden) frame = requestAnimationFrame(tick);
  }

  new ResizeObserver(resize).observe(canvas);
  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    playback();
  }).observe(canvas);
  still.addEventListener('change', playback);
  document.addEventListener('visibilitychange', playback);
})();
