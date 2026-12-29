// проверка в браузере: node test/serve.js 8126 — отдаёт сцену и дом test/<имя>.json (?h=имя)
const http = require('http'), fs = require('fs'), path = require('path'), W = path.join(__dirname, '../../../Markaryan/LiveStudio');
const T = { html: 'text/html; charset=utf-8', js: 'text/javascript; charset=utf-8', json: 'application/json', webp: 'image/webp' };
http.createServer((q, r) => { const u = new URL(q.url, 'http://x'), m = u.pathname.match(/^\/([\w-]+)\/(.*)$/), f = m ? m[2] || 'index.html' : ''; if (!m) { r.writeHead(404); return r.end(); }
  if (f === 'house.json') { const j = JSON.parse(fs.readFileSync(path.join(__dirname, m[1] + '.json'))); Object.assign(j, { low: true, buildPrice: '2 кредита' }, JSON.parse(process.env.EXTRA || '{}')); r.writeHead(200, { 'content-type': T.json }); return r.end(JSON.stringify(j)); }
  if (f === 'eng.json') { r.writeHead(200, { 'content-type': T.json }); return r.end(fs.readFileSync(path.join(__dirname, 'eng.json'))); }
  fs.readFile(path.join(W, f), (e, d) => { r.writeHead(e ? 404 : 200, { 'content-type': T[f.split('.').pop()] || 'application/octet-stream' }); r.end(d); });
}).listen(+process.argv[2] || 8126);
