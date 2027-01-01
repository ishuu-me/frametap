// DitherImageBackground, adapted for the static FrameTap page.
const BAYER_8X8_BYTES = new Uint8Array(
  [
    0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26, 12, 44, 4, 36,
    14, 46, 6, 38, 60, 28, 52, 20, 62, 30, 54, 22, 3, 35, 11, 43, 1, 33, 9, 41,
    51, 19, 59, 27, 49, 17, 57, 25, 15, 47, 7, 39, 13, 45, 5, 37, 63, 31, 55,
    23, 61, 29, 53, 21,
  ].map((v) => Math.round(((v + 0.5) / 64) * 255)),
);
// Reproduce the three existing CSS gradients at the current panel dimensions.
function backdrop(width, height) {
  const source = document.createElement('canvas');
  source.width = width;
  source.height = height;
  const ctx = source.getContext('2d');
  function layer(x, y, w, h, rotation, angle, stops) {
    ctx.save();
    ctx.translate(x * width, y * height);
    ctx.rotate(rotation * Math.PI / 180);
    const a = angle * Math.PI / 180;
    const dx = Math.sin(a), dy = -Math.cos(a);
    const rx = w * width / 2, ry = h * height / 2;
    const r = rx * Math.abs(dx) + ry * Math.abs(dy);
    const gradient = ctx.createLinearGradient(-dx*r, -dy*r, dx*r, dy*r);
    stops.forEach(([position, color]) => gradient.addColorStop(position, color));
    ctx.fillStyle = gradient;
    ctx.beginPath();
    if (rotation) ctx.ellipse(0, 0, rx, ry, 0, 0, Math.PI * 2);
    else ctx.rect(-rx, -ry, rx*2, ry*2);
    ctx.fill();
    ctx.restore();
  }
  layer(.5,.5,1,1,0,145,[[0,'#dbecff'],[.42,'#87b0ff'],[.68,'#4156d9'],[1,'#231e86']]);
  layer(.88,.96,1.32,1.68,-36,175,[[0,'#eff4ff'],[.06,'#92acff'],[.19,'#415afa'],[.46,'#111578']]);
  layer(.12,1.085,1.72,1.63,36,175,[[0,'#d9eeff'],[.04,'#829dff'],[.18,'#394ce0'],[.45,'#151070']]);
  return ctx.getImageData(0, 0, width, height).data;
}

function dither(panel) {
  const canvas = document.createElement('canvas');
  const ctx = canvas.getContext('2d');
  if (!ctx) return;
  canvas.setAttribute('aria-hidden','true');
  panel.prepend(canvas);
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  let width, height, pixels, frame, start, focus = 0, target = 0;
  function draw(now) {
    start ??= now;
    const progress = reduced.matches ? 1 : 1 - (1 - Math.min(1,(now-start)/850)) ** 4;
    focus = reduced.matches ? 0 : focus + (target - focus) * .2;
    if (Math.abs(target - focus) < .01) focus = target;
    const base = 3 * (1 + (1-progress)*3.8);
    const cell = base + (1.35-base)*focus*.85;
    const cols = Math.ceil(width/cell), rows = Math.ceil(height/cell);
    canvas.width = cols;
    canvas.height = rows;
    const output = ctx.createImageData(cols, rows);
    const data = output.data;
    for (let y=0; y<rows; y++) {
      const row = Math.floor((y+.5)*height/rows)*width;
      for (let x=0; x<cols; x++) {
        const i = 4*(row + Math.floor((x+.5)*width/cols));
        const luma = (.2126*pixels[i]+.7152*pixels[i+1]+.0722*pixels[i+2])/255;
        const threshold = BAYER_8X8_BYTES[(y%8)*8+x%8]/255-.5;
        const q = Math.round(luma*4 + threshold*(1-.78*focus))/4;
        const ratio = q/Math.max(.002,luma);
        const lift = (q-luma)/Math.max(.002,1-luma);
        for (let c=0; c<3; c++) {
          const value = pixels[i+c];
          const shaded = q<=luma ? value*ratio :
            .55*Math.min(255,value*ratio)+.45*(value+(255-value)*lift);
          data[4*(y*cols+x)+c] = shaded + (value-shaded)*focus*.35;
        }
        data[4*(y*cols+x)+3] = 255;
      }
    }
    ctx.putImageData(output,0,0);
    canvas.style.opacity = Math.min(1,progress/.28)*.68;
    frame = progress < 1 || (!reduced.matches && focus !== target) ? requestAnimationFrame(draw) : 0;
  }
  function schedule() {
    if (pixels && !frame) frame = requestAnimationFrame(draw);
  }
  new ResizeObserver(() => {
    width = panel.clientWidth;
    height = panel.clientHeight;
    if (!width || !height) return;
    pixels = backdrop(width,height);
    schedule();
  }).observe(panel);
  panel.addEventListener('pointerenter', e => {
    if (e.pointerType === 'mouse') { target = 1; schedule(); }
  });
  panel.addEventListener('pointerleave', () => { target = 0; schedule(); });
  reduced.addEventListener('change', schedule);
}
dither(document.querySelector('.demo'));
