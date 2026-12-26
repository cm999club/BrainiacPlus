// Serves PhotoCraft's web build and a small WebGL2 test page, and prints what
// the pages say. node server.js <folder of the web build>
const http = require('http'), fs = require('fs'), path = require('path');
const root = process.argv[2];
const notes = fs.readFileSync(path.join(__dirname, 'notes.js'), 'utf8');
const kinds = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html' };
const tell = (who) => `<script>window.NOTE = (m) => fetch('/note?${who}', { method: 'POST', body: m });</script>`;
http.createServer((q, r) => {
  const url = new URL(q.url, 'http://x');
  if (url.pathname === '/note') {
    let words = '';
    q.on('data', (d) => (words += d)).on('end', () => {
      console.log(new Date().toISOString().slice(11, 19), url.search.slice(1), words.slice(0, 400));
      r.end();
    });
    return;
  }
  if (url.pathname === '/shot') {
    const parts = [];
    q.on('data', (d) => parts.push(d)).on('end', () => {
      const name = url.search.slice(1).replace(/[^\w-]/g, '');
      if (process.argv[3]) { fs.writeFileSync(path.join(process.argv[3], `page-${name}.png`), Buffer.concat(parts)); }
      r.end();
    });
    return;
  }
  const who = url.searchParams.get('who') ?? 'someone';
  let file = url.pathname === '/' ? '/index.html' : url.pathname.replace('/app/snippets', '/snippets');
  if (file === '/test') {
    r.setHeader('content-type', 'text/html');
    return r.end(tell(who) + fs.readFileSync(path.join(__dirname, 'test.html'), 'utf8'));
  }
  fs.readFile(path.join(root, file), (e, data) => {
    if (e) { r.statusCode = 404; return r.end(); }
    r.setHeader('content-type', kinds[path.extname(file)] ?? 'application/octet-stream');
    r.end(file === '/index.html' ? String(data).replace('<head>', who.endsWith('plain') ? '<head>' : `<head>${tell(who)}<script>${notes}</script>`) : data);
  });
}).listen(9471, '127.0.0.1');
