const $ = id => document.getElementById(id);
const canvas = $('map-canvas'), context = canvas.getContext('2d');
const graphURL = new URL('../../graph.json', import.meta.url);
const siteRoot = new URL('./', graphURL);
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
let worker, controller, watchdog, generation = 0;
let nodes = [], edges = [], positions = [], degree = [], selected = -1, hovered = -1;
let mode = reducedMotion.matches ? 'still' : 'animated';
let view = {x: 0, y: 0, scale: 1}, width = 0, height = 0, firstFrame = true, followLayout = true;
let drawing = false, gesture, listLimit = 50, matches = [], failed = false;
const pins = new Set();

function post(message) { worker?.postMessage(message); }
function motionState(reheat = false) {
  post({type: 'state', mode, hidden: document.hidden, reheat});
  $('map-motion').textContent = mode === 'animated' ? 'Pause' : 'Animate';
  $('map-motion-status').textContent = mode === 'paused' ? 'Paused' : mode === 'still' ? 'Motion reduced' : 'Simulating';
}
function fail(message) {
  failed = true; clearTimeout(watchdog); worker?.terminate(); worker = undefined;
  $('map-status').textContent = `${message} ${nodes.length ? 'Use the note links below or return to the overview.' : 'Return to the overview to browse notes.'}`;
  $('map-retry').hidden = false;
  $('map-motion-status').textContent = 'Map unavailable';
  $('map-motion').disabled = true; $('map-pin').disabled = true;
}
function safeURL(path) {
  if (typeof path !== 'string' || !path.startsWith('/') || path.startsWith('//') || /[?#\\\u0000-\u001f]/.test(path)) throw new Error('MAP_INVALID: invalid note URL');
  const decoded = decodeURIComponent(path);
  if (decoded.includes('\\') || decoded.split('/').some(part => part === '.' || part === '..')) throw new Error('MAP_INVALID: invalid note path');
  const url = new URL(`.${path}`, siteRoot);
  if (url.origin !== siteRoot.origin || !url.pathname.startsWith(siteRoot.pathname)) throw new Error('MAP_INVALID: note escapes the site');
  return url.href;
}
async function readGraph(signal) {
  const response = await fetch(graphURL, {signal});
  if (!response.ok) throw new Error(`Graph could not be loaded (HTTP ${response.status}).`);
  const reader = response.body.getReader(), decoder = new TextDecoder('utf-8', {fatal: true});
  let bytes = 0, source = '';
  for (;;) {
    const {value, done} = await reader.read();
    if (done) break;
    bytes += value.byteLength;
    if (bytes > 8388608) { await reader.cancel(); throw new Error('MAP_LIMIT: graph exceeds 8 MiB.'); }
    source += decoder.decode(value, {stream: true});
  }
  return source + decoder.decode();
}
async function load() {
  const current = ++generation;
  worker?.terminate(); controller?.abort(); clearTimeout(watchdog);
  const requestController = new AbortController(); controller = requestController;
  const timeout = setTimeout(() => requestController.abort(), 15000);
  failed = false; nodes = []; edges = []; positions = []; pins.clear(); selected = -1; hovered = -1;
  firstFrame = true; followLayout = true; listLimit = 50;
  $('map-selection').hidden = true; $('map-query').disabled = true; $('map-query').value = '';
  $('map-notes').replaceChildren(); $('map-count').textContent = ''; $('map-more').hidden = true;
  $('map-retry').hidden = true; $('map-status').textContent = 'Loading the map…';
  for (const id of ['map-in', 'map-out', 'map-fit', 'map-motion']) $(id).disabled = true;
  drawSoon();
  try {
    const source = await readGraph(requestController.signal);
    if (current !== generation) return;
    worker = new Worker(new URL('./map-worker.js', import.meta.url), {type: 'module'});
    worker.onerror = () => { if (current === generation) fail('The map worker could not start.'); };
    worker.onmessageerror = () => { if (current === generation) fail('The map worker returned an unreadable frame.'); };
    worker.onmessage = ({data}) => {
      if (current !== generation || failed) return;
      try {
        if (data.type === 'error') throw new Error(data.error);
        if (data.type === 'loaded') {
          clearTimeout(watchdog);
          nodes = data.nodes.map(node => ({...node, href: safeURL(node.url)})); edges = data.edges;
          degree = new Array(nodes.length).fill(0);
          for (const [a, b] of edges) { degree[a]++; degree[b]++; }
          $('map-status').textContent = nodes.length ? `${nodes.length} published notes · ${edges.length} connections` : 'No published notes in this graph.';
          $('map-query').disabled = false; $('map-pin').disabled = false;
          for (const id of ['map-in', 'map-out', 'map-fit', 'map-motion']) $(id).disabled = !nodes.length;
          renderList();
        } else if (data.type === 'frame') {
          positions = data.positions;
          if (positions.length !== nodes.length * 2 || !positions.every(Number.isFinite)) throw new Error('MAP_INVALID: invalid simulation frame');
          if (firstFrame || followLayout) fit();
          firstFrame = false;
          $('map-motion-status').textContent = mode === 'paused' ? 'Paused' : mode === 'still' ? 'Motion reduced' : data.active ? 'Simulating' : 'Settled';
          drawSoon();
        }
      } catch (error) { fail(error.message); }
    };
    watchdog = setTimeout(() => { if (current === generation) fail('The map worker did not respond.'); }, 15000);
    post({type: 'load', source, mode, hidden: document.hidden});
    $('map-motion').textContent = mode === 'animated' ? 'Pause' : 'Animate';
  } catch (error) { if (current === generation) fail(error.name === 'AbortError' ? 'Loading the graph timed out.' : error.message); }
  finally { clearTimeout(timeout); }
}

function renderList() {
  const query = $('map-query').value.trim().toLocaleLowerCase();
  matches = nodes.map((node, index) => ({node, index})).filter(({node}) => `${node.title}\n${node.slug}`.toLocaleLowerCase().includes(query));
  $('map-count').textContent = `${matches.length} matching notes${matches.length > listLimit ? ` · showing ${listLimit}` : ''}`;
  const fragment = document.createDocumentFragment();
  for (const {node, index} of matches.slice(0, listLimit)) {
    const item = document.createElement('li'), button = document.createElement('button'), path = document.createElement('small'), link = document.createElement('a');
    button.dataset.index = index; button.setAttribute('aria-pressed', String(selected === index));
    button.append(document.createTextNode(node.title)); path.textContent = node.slug; button.append(path);
    button.addEventListener('click', () => select(index, true));
    link.href = node.href; link.textContent = 'Open'; link.setAttribute('aria-label', `Open ${node.title} (${node.slug})`);
    item.append(button, link); fragment.append(item);
  }
  $('map-notes').replaceChildren(fragment);
  $('map-more').hidden = matches.length <= listLimit;
}
function select(index, center = false) {
  selected = index;
  const node = nodes[index]; if (!node) return;
  $('map-selection').hidden = false;
  $('map-selected-title').textContent = node.title; $('map-selected-path').textContent = node.slug;
  $('map-open').href = node.href;
  $('map-pin').textContent = pins.has(index) ? 'Unpin note' : 'Pin note';
  $('map-pin').setAttribute('aria-pressed', String(pins.has(index)));
  for (const button of $('map-notes').querySelectorAll('button')) button.setAttribute('aria-pressed', String(Number(button.dataset.index) === index));
  if (center && positions.length) {
    followLayout = false;
    view.scale = Math.max(view.scale, 1);
    view.x = -positions[index * 2] * view.scale; view.y = -positions[index * 2 + 1] * view.scale;
  }
  drawSoon();
}
function fit() {
  if (!positions.length) { view = {x: 0, y: 0, scale: 1}; drawSoon(); return; }
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
  for (let i = 0; i < positions.length; i += 2) {
    minX = Math.min(minX, positions[i]); maxX = Math.max(maxX, positions[i]);
    minY = Math.min(minY, positions[i + 1]); maxY = Math.max(maxY, positions[i + 1]);
  }
  const scale = Math.max(.0001, Math.min(2, (width - 70) / Math.max(100, maxX - minX), (height - 70) / Math.max(100, maxY - minY)));
  view = {scale, x: -(minX + maxX) / 2 * scale, y: -(minY + maxY) / 2 * scale}; drawSoon();
}
function zoom(factor, x = width / 2, y = height / 2) {
  followLayout = false;
  const next = Math.max(.0001, Math.min(8, view.scale * factor)), ratio = next / view.scale;
  view.x = x - width / 2 - (x - width / 2 - view.x) * ratio;
  view.y = y - height / 2 - (y - height / 2 - view.y) * ratio;
  view.scale = next; drawSoon();
}
function screen(index) { return [width / 2 + view.x + positions[index * 2] * view.scale, height / 2 + view.y + positions[index * 2 + 1] * view.scale]; }
function radius(index) { return Math.min(9, 3.5 + Math.sqrt(degree[index] || 0)); }
function hit(x, y) {
  let best = -1, distance = 144;
  for (let i = 0; i < nodes.length && positions.length; i++) {
    const [sx, sy] = screen(i), d = (sx - x) ** 2 + (sy - y) ** 2;
    if (d < distance) { distance = d; best = i; }
  }
  return best;
}
function drawSoon() {
  if (drawing || document.hidden) return;
  drawing = true; requestAnimationFrame(() => { drawing = false; draw(); });
}
function draw() {
  if (!context) return;
  const ratio = Math.min(devicePixelRatio || 1, 2);
  context.setTransform(ratio, 0, 0, ratio, 0, 0); context.clearRect(0, 0, width, height);
  if (positions.length !== nodes.length * 2) return;
  const focus = hovered >= 0 ? hovered : selected;
  const nearby = new Set(focus < 0 ? [] : [focus]);
  context.lineWidth = .8; context.strokeStyle = '#82957c'; context.beginPath();
  for (const [a, b] of edges) {
    const [ax, ay] = screen(a), [bx, by] = screen(b);
    context.moveTo(ax, ay); context.lineTo(bx, by);
    if (a === focus) nearby.add(b); if (b === focus) nearby.add(a);
  }
  context.stroke();
  if (focus >= 0) {
    context.strokeStyle = '#587652'; context.lineWidth = 1.5; context.beginPath();
    for (const [a, b] of edges) if (a === focus || b === focus) { const [ax, ay] = screen(a), [bx, by] = screen(b); context.moveTo(ax, ay); context.lineTo(bx, by); }
    context.stroke();
  }
  context.font = '12px system-ui'; context.textAlign = 'center';
  const labels = focus < 0 ? [] : [focus];
  for (let i = 0; i < nodes.length; i++) {
    const [x, y] = screen(i), r = radius(i);
    if (x < -150 || y < -30 || x > width + 150 || y > height + 30) continue;
    context.fillStyle = i === focus ? '#a25727' : nearby.has(i) ? '#345944' : '#6b896a';
    context.beginPath(); context.arc(x, y, r, 0, Math.PI * 2); context.fill();
    if (pins.has(i)) { context.strokeStyle = '#27332e'; context.lineWidth = 1.5; context.beginPath(); context.arc(x, y, r + 3, 0, Math.PI * 2); context.stroke(); }
    if (i !== focus && ((nearby.has(i) && nearby.size <= 40) || (view.scale > 1.1 && nodes.length <= 250))) labels.push(i);
  }
  // Selected titles take priority; the list keeps full names when labels collide.
  const occupied = [];
  for (const i of labels) {
    const [sx, sy] = screen(i);
    if (sx < 0 || sy < 0 || sx > width || sy > height) continue;
    // A shared title carries its folder in full, so two labels never read the same.
    const {title: name, path} = nodes[i], clip = (text, max) => text.length > max ? `${text.slice(0, max - 3)}…` : text;
    const title = path ? `${clip(name, Math.max(12, 42 - path.length - 3))} · ${path}` : clip(name, 42);
    const half = context.measureText(title).width / 2 + 4;
    const x = Math.max(half, Math.min(width - half, sx));
    const y = sy + radius(i) + 20 < height ? sy + radius(i) + 17 : sy - radius(i) - 8;
    const box = [x - half, y - 13, x + half, y + 4];
    if (occupied.some(([left, top, right, bottom]) => box[0] < right && box[2] > left && box[1] < bottom && box[3] > top)) continue;
    occupied.push(box);
    context.lineWidth = 4; context.strokeStyle = '#fbfaf7'; context.strokeText(title, x, y);
    context.fillStyle = '#27332e'; context.fillText(title, x, y);
  }
}

function point(event) { const box = canvas.getBoundingClientRect(); return [event.clientX - box.left, event.clientY - box.top]; }
function finishGesture(event, canceled = false) {
  if (!gesture || gesture.id !== event.pointerId) return;
  const previous = gesture; gesture = undefined;
  if (canvas.hasPointerCapture(event.pointerId)) canvas.releasePointerCapture(event.pointerId);
  if (previous.node >= 0 && previous.moved && !pins.has(previous.node)) post({type: 'release', index: previous.node});
  if (!canceled && !previous.moved && previous.node >= 0) location.assign(nodes[previous.node].href);
}
canvas.addEventListener('pointerdown', event => {
  if (!event.isPrimary || event.button !== 0 || gesture || !positions.length) return;
  const [x, y] = point(event); const node = hit(x, y);
  followLayout = false; canvas.focus(); canvas.setPointerCapture(event.pointerId);
  gesture = {id: event.pointerId, node, startX: x, startY: y, lastX: x, lastY: y, moved: false};
  if (node >= 0) select(node);
});
canvas.addEventListener('pointermove', event => {
  const [x, y] = point(event);
  if (!gesture) { const next = hit(x, y); if (next !== hovered) { hovered = next; canvas.style.cursor = next < 0 ? 'grab' : 'pointer'; drawSoon(); } return; }
  if (gesture.id !== event.pointerId) return;
  if (Math.hypot(x - gesture.startX, y - gesture.startY) > 4) gesture.moved = true;
  if (gesture.moved) {
    if (gesture.node >= 0) {
      const wx = (x - width / 2 - view.x) / view.scale, wy = (y - height / 2 - view.y) / view.scale;
      if (Math.abs(wx) <= 100000 && Math.abs(wy) <= 100000) {
        positions[gesture.node * 2] = wx; positions[gesture.node * 2 + 1] = wy;
        post({type: 'pin', index: gesture.node, x: wx, y: wy});
      }
    } else { view.x += x - gesture.lastX; view.y += y - gesture.lastY; }
    drawSoon();
  }
  gesture.lastX = x; gesture.lastY = y;
});
canvas.addEventListener('pointerup', event => finishGesture(event));
canvas.addEventListener('pointercancel', event => finishGesture(event, true));
canvas.addEventListener('lostpointercapture', event => finishGesture(event, true));
canvas.addEventListener('pointerleave', () => { hovered = -1; drawSoon(); });
canvas.addEventListener('wheel', event => { event.preventDefault(); zoom(Math.exp(-Math.max(-100, Math.min(100, event.deltaY)) * .004), ...point(event)); }, {passive: false});
canvas.addEventListener('keydown', event => {
  if (event.ctrlKey || event.metaKey || event.altKey) return;
  const moves = {ArrowLeft: [45, 0], ArrowRight: [-45, 0], ArrowUp: [0, 45], ArrowDown: [0, -45]};
  if (moves[event.key]) { followLayout = false; view.x += moves[event.key][0]; view.y += moves[event.key][1]; drawSoon(); }
  else if (event.key === '+' || event.key === '=') zoom(1.25);
  else if (event.key === '-') zoom(.8);
  else if (event.key === '0') { followLayout = true; fit(); }
  else return;
  event.preventDefault();
});
$('map-in').onclick = () => zoom(1.25);
$('map-out').onclick = () => zoom(.8);
$('map-fit').onclick = () => { followLayout = true; fit(); };
$('map-motion').onclick = () => { mode = mode === 'animated' ? 'paused' : 'animated'; motionState(mode === 'animated'); };
$('map-pin').onclick = () => {
  if (selected < 0 || !positions.length) return;
  if (pins.has(selected)) { pins.delete(selected); post({type: 'release', index: selected}); }
  else { pins.add(selected); post({type: 'pin', index: selected, x: positions[selected * 2], y: positions[selected * 2 + 1]}); }
  select(selected);
};
$('map-query').oninput = () => { listLimit = 50; renderList(); };
$('map-more').onclick = () => { listLimit += 50; renderList(); };
$('map-retry').onclick = load;
reducedMotion.addEventListener('change', event => { mode = event.matches ? 'still' : 'animated'; motionState(); });
document.addEventListener('visibilitychange', () => { motionState(); if (!document.hidden) drawSoon(); });
addEventListener('pagehide', () => { ++generation; worker?.terminate(); worker = undefined; controller?.abort(); clearTimeout(watchdog); });
addEventListener('pageshow', event => { if (event.persisted) load(); });
new ResizeObserver(() => {
  const rect = canvas.getBoundingClientRect(), ratio = Math.min(devicePixelRatio || 1, 2);
  width = rect.width; height = rect.height;
  canvas.width = Math.round(width * ratio); canvas.height = Math.round(height * ratio);
  if (followLayout) fit(); else drawSoon();
}).observe(canvas);
if (context) load(); else fail('Canvas is unavailable in this browser.');
