// Usage: node cdp_shot.mjs <ws-url> <out.png>
const [ws, out] = process.argv.slice(2);
const fs = await import('node:fs');
const sock = new WebSocket(ws);
let id = 0; const pending = new Map();
const call = (method, params = {}) => new Promise(r => { const i = ++id; pending.set(i, r); sock.send(JSON.stringify({ id: i, method, params })); });
sock.onmessage = e => { const m = JSON.parse(e.data); if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); } };
await new Promise(r => sock.onopen = r);
await new Promise(r => setTimeout(r, 1500));
const log = await call('Runtime.evaluate', { expression: "document.getElementById('log').textContent", returnByValue: true });
console.log(log.result?.result?.value);
const v = await call('Runtime.evaluate', { expression: "(()=>{const v=document.getElementById('v');return v.videoWidth+'x'+v.videoHeight+' t='+v.currentTime.toFixed(2)})()", returnByValue: true });
console.log('video:', v.result?.result?.value);
const shot = await call('Page.captureScreenshot', { format: 'png' });
fs.writeFileSync(out, Buffer.from(shot.result.data, 'base64'));
console.log('saved', out);
sock.close();
