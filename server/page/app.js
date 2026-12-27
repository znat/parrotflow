const $ = (s) => document.querySelector(s), RATE = 16000, LONGEST = 29.5, wait = (ms) => new Promise((r) => setTimeout(r, ms));
// The key comes in the link once, then leaves the address bar.
const given = new URLSearchParams(location.hash.slice(1)).get('k');
if (location.hash) { if (given) try { localStorage.demoKey = given; } catch {} history.replaceState(null, '', location.pathname); }
let key = given; try { key ??= localStorage.demoKey; } catch {}
const ask = (path, body) => fetch(path, { method: body ? 'POST' : 'GET', body, headers: { 'x-demo-key': key ?? '' } });
const text = $('#text'), pill = $('#pill'), bars = [...document.querySelectorAll('.meter i')], status = (s) => { $('#status').textContent = s; };
bars.forEach((b, i) => b.style.setProperty('--n', i));
const NAMES = { idle: 'Hold to talk', recording: 'Listening', working: 'Transcribing…' };
function state(s) { pill.dataset.state = s; $('#say').textContent = NAMES[s]; if (s !== 'recording') bars.forEach((b) => b.style.removeProperty('--v')); }

const gate = $('#gate'), code = $('#code'), lock = (on) => { gate.hidden = !on; pill.disabled = on; if (on) gate.scrollIntoView({ block: 'center' }); };
// A server nobody used for a while is off. The first call starts it.
let awake = false; const WAKING = 'Waking the app up. This takes a few seconds, only the first time.', READY = 'Ready. Hold the pill and talk.';
async function wake() {
  const slow = setTimeout(() => { if (!busy) status(WAKING); }, 700);
  let r; try { r = await ask('/api/wake'); } catch { if ($('#status').textContent === WAKING) status('No answer from the server. Check your connection.'); return false; } finally { clearTimeout(slow); }
  lock(r.status === 401); awake = r.ok; if ($('#status').textContent === WAKING && !busy) status(r.ok ? READY : ''); return r.ok;
}
gate.onsubmit = async (e) => {
  e.preventDefault(); key = code.value.trim().replace(/^.*k=/, ''); if (!key) return; $('#wrong').textContent = 'Checking…';
  if (await wake()) { try { localStorage.demoKey = key; } catch {} $('#wrong').textContent = ''; status(READY); }
  else $('#wrong').textContent = gate.hidden ? '' : 'This code does not work. Check it and try again.';
};

let used = Date.now(), mic, shut;   // the microphone stays open for 20 s after a dictation, so the next one starts at once
async function open() {
  clearTimeout(shut);
  if (mic?.ctx.state === 'running' && mic.stream.active) return mic;
  const stream = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: false, noiseSuppression: false, autoGainControl: true } });
  let ctx, src; try { ctx = new AudioContext({ sampleRate: RATE }); src = ctx.createMediaStreamSource(stream); } catch { ctx = new AudioContext(); src = ctx.createMediaStreamSource(stream); }
  await ctx.resume(); await ctx.audioWorklet.addModule('mic.js'); const node = new AudioWorkletNode(ctx, 'mic', { numberOfOutputs: 0 }); node.port.onmessage = ({ data }) => take(data, ctx.sampleRate); src.connect(node);
  return (mic = { stream, ctx });
}
function close() { mic?.stream.getTracks().forEach((t) => t.stop()); mic?.ctx.close(); mic = null; }

let on = false, parts = [], n = 0, loud = 0, level = 0;
function take(x, rate) {
  if (!on) return;
  if (rate !== RATE) { const k = rate / RATE, o = new Float32Array(Math.floor(x.length / k)); for (let i = 0; i < o.length; i++) { const a = Math.floor(i * k), b = Math.max(a + 1, Math.floor((i + 1) * k)); let s = 0; for (let j = a; j < b; j++) s += x[j]; o[i] = s / (b - a); } x = o; }
  parts.push(x); n += x.length; const rms = Math.sqrt(x.reduce((s, v) => s + v * v, 0) / x.length); if (rms > 0.006) loud += x.length;
  level = level * 0.6 + Math.min(1, rms * 12) * 0.4; bars.forEach((b, i) => b.style.setProperty('--v', level * [0.42, 0.72, 1, 0.72, 0.42][i])); if (n > LONGEST * RATE) stop();
}
function pcm() { const o = new Int16Array(n); let at = 0; for (const p of parts) for (const v of p) o[at++] = Math.max(-1, Math.min(1, v)) * 32767; return o; }

let wanted = false, busy = false;
async function start() {
  if (wanted || busy) return; wanted = true; status(''); if (!awake) wake(); parts = []; n = loud = level = 0;
  try { await open(); } catch (e) { wanted = locked = false; state('idle'); status(e?.name === 'NotAllowedError' ? 'The microphone is blocked. Allow it for this page, then try again.' : e?.name === 'NotFoundError' ? 'No microphone found.' : 'The microphone did not open. Try again.'); return; }
  if (!wanted) { state('idle'); status(READY); return; }
  on = true; state('recording');
}
async function stop() {
  if (!wanted) return; wanted = locked = false; if (!on) return;
  await wait(150); on = false; shut = setTimeout(close, 20000);
  if (n < RATE * 0.3 || loud < RATE * 0.1) { state('idle'); status('No speech heard.'); return; }
  busy = true; state('working'); const t = performance.now(), slow = setTimeout(() => status(awake ? 'Still working on it.' : WAKING), awake ? 4000 : 700);
  try { await hear(pcm(), t); } finally { clearTimeout(slow); used = Date.now(); busy = false; state('idle'); }
}
const SAY = { 401: 'Not written: this demo needs its code. Paste it at the top.', 413: 'That was too long. Keep it under 30 seconds.', 429: 'You have reached the demo limit. Try again later, or install the app: it has no limit.' };
async function hear(sound, t) {
  let r; try { r = await ask('/api/hear', sound); } catch { status('No answer from the server. Check your connection and try again.'); return; }
  if (!r.ok) { lock(r.status === 401); status(SAY[r.status] ?? 'Something went wrong on the server. Try again.'); return; }
  awake = true; const d = await r.json(); if (!d.final) { status('No speech heard.'); return; }
  status(''); paste(d.final); show(d, performance.now() - t);
}
// Lands at the caret and keeps the browser's undo, like a paste.
function paste(s) {
  const a = text.selectionStart, before = text.value.slice(0, a); if (before && !/\s$/.test(before)) s = ' ' + s;
  const had = document.activeElement === text; text.focus({ preventScroll: true }); if (!document.execCommand('insertText', false, s)) text.setRangeText(s, a, text.selectionEnd, 'end'); if (!had) text.blur();
}
function show(d, ms) {
  const a = d.heard.split(/\s+/), b = d.final.split(/\s+/), L = Array.from({ length: a.length + 1 }, () => new Uint16Array(b.length + 1)), out = [];
  for (let i = a.length - 1; i >= 0; i--) for (let j = b.length - 1; j >= 0; j--) L[i][j] = a[i] === b[j] ? L[i + 1][j + 1] + 1 : Math.max(L[i + 1][j], L[i][j + 1]);
  const add = (k, w) => (out.at(-1)?.k === k ? out.at(-1).w.push(w) : out.push({ k, w: [w] }));
  for (let i = 0, j = 0; i < a.length || j < b.length;) { if (i < a.length && j < b.length && a[i] === b[j]) { add('', a[i]); i++; j++; } else if (j >= b.length || (i < a.length && L[i + 1][j] >= L[i][j + 1])) add('del', a[i++]); else add('ins', b[j++]); }
  $('#diff').replaceChildren(...out.flatMap(({ k, w }) => { const e = k ? document.createElement(k) : document.createTextNode(w.join(' ')); if (k) e.textContent = w.join(' '); return [e, ' ']; }));
  $('#meta').textContent = `${d.heard === d.final ? 'Nothing to change. ' : ''}Written ${(ms / 1000).toFixed(1)} s after you let go`; $('#last').hidden = false;
}

// Hold, or tap once to start and once to stop.
let pressed = 0, locked = false;
function down() { if (busy || pill.disabled) return; if (locked) { pressed = 0; stop(); return; } pressed = performance.now(); start(); }
function up() { if (!pressed) return; const held = performance.now() - pressed; pressed = 0; if (held < 350) locked = wanted; else stop(); }
pill.onpointerdown = (e) => { if (e.button) return; e.preventDefault(); pill.setPointerCapture(e.pointerId); down(); }; pill.onpointerup = pill.onpointercancel = up; pill.oncontextmenu = (e) => e.preventDefault();
const mine = (e) => (e.code === 'Space' && !e.target.matches?.('textarea, input, a, button:not(#pill)')) || (e.code === 'Enter' && e.target === pill);
addEventListener('keydown', (e) => { if (mine(e)) { e.preventDefault(); if (!e.repeat) down(); } }); addEventListener('keyup', (e) => { if (mine(e)) { e.preventDefault(); up(); } });
// In the message, a short Space types a space. Held, it takes that space back and records.
let hold = 0, space = false; const inText = (e) => e.code === 'Space' && e.target === text && !e.isComposing && !e.metaKey && !e.ctrlKey && !e.altKey && !e.shiftKey && matchMedia('(hover: hover)').matches;
text.addEventListener('keydown', (e) => {
  if (!inText(e)) { clearTimeout(hold); return; }
  if (e.repeat || space || busy || locked) { e.preventDefault(); if (locked && !e.repeat) down(); return; }
  clearTimeout(hold); hold = setTimeout(() => { if (pill.disabled) return; if (text.value[text.selectionStart - 1] === ' ') document.execCommand('delete'); space = true; down(); pressed &&= pressed - 350; }, 300);
});
text.addEventListener('keyup', (e) => { if (e.code !== 'Space') return; clearTimeout(hold); if (space) { space = false; up(); } });
addEventListener('blur', () => { clearTimeout(hold); space = false;  if (pressed) { pressed = 0; stop(); } }); addEventListener('pagehide', close);
$('#clear').onclick = () => { text.value = ''; $('#last').hidden = true; status(''); };
if (!navigator.mediaDevices) { pill.disabled = true; status('This browser gives no access to a microphone here.'); }
window.demo = { hear, state };
wake();
setInterval(() => { if (Date.now() - used > 55e3) awake = false; }, 5000);
