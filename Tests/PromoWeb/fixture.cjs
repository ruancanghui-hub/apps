// Disposable, local-only sample entries. The test never contacts real stores.
const { createServer } = require('node:http');
const { readFileSync } = require('node:fs');
const path = require('node:path');

const assets = path.resolve(__dirname, '../../Sources/AppShelf/PromoSite');
const products = [
  ['orchard','果园蛇蛇','绕过树篱，收集成熟的苹果','#81d74f','#289d56','<path d="M26 73Q76 80 56 52Q40 27 73 32" fill="none" stroke="white" stroke-width="20" stroke-linecap="round"/><circle cx="73" cy="29" r="4" fill="#173e2e"/>'],
  ['pairs','麻薯连连看','在一桌甜点里找出相同的麻薯','#ffb892','#fe7586','<path d="M14 61C15 13 84 9 86 61Q86 80 50 80T14 61" fill="#fff2db"/><g fill="#74312f"><circle cx="37" cy="50" r="4"/><circle cx="63" cy="50" r="4"/></g><path d="M45 57Q50 64 55 57" stroke="#e9916a" stroke-width="4" fill="none"/><ellipse cx="48" cy="24" rx="15" ry="8" fill="#ff776b"/>'],
  ['spark','星狐弹弹','借助星球引力，弹向下一片星空','#9e84ff','#4a36bb','<path d="m50 13 11 24 27 3-20 18 6 27-24-14-24 14 6-27-20-18 27-3Z" fill="#ffe27d"/><path d="M22 76Q102 36 89 31" stroke="#fff" stroke-width="4" fill="none"/>'],
  ['racing','逐风卡丁','沿海岸弯道漂移，挑战计时赛','#ff843b','#ed3428','<path d="M22 28h33L32 72H10ZM63 28h27L68 72H41Z" fill="#fff" transform="skewX(-6)"/>'],
  ['wave','泡泡星战','组合三种颜色，解开泡泡阵','#6ad7ff','#7754ea','<circle cx="56" cy="45" r="26" fill="#bafdfa"/><circle cx="29" cy="63" r="15" fill="#ffc748"/>'],
  ['todo','LessDo','把今天要做的事整理成一张清单','#3c9dfd','#1e54db','<path d="m22 52 19 18 37-41" stroke="white" stroke-width="12" stroke-linecap="round" stroke-linejoin="round" fill="none"/>'],
  ['days','365 Till','记录纪念日和重要日子的倒计时','#ffce57','#fe8442','<rect x="20" y="25" width="60" height="56" rx="10" fill="#fff"/><path d="M21 42h58M37 17v13M63 17v13" stroke="#cc5540" stroke-width="6" stroke-linecap="round"/><circle cx="50" cy="60" r="9" fill="#ffad48"/>'],
  ['timer','Refocus','跟着计时器专注一件事','#54ceae','#1aa88d','<circle cx="50" cy="50" r="27" stroke="white" stroke-width="8" fill="none"/><path d="M50 34v17l13 9" fill="none" stroke="#fff" stroke-width="6" stroke-linecap="round"/>']
];

function data() {
  const items = {};
  products.forEach(([code,name,summary], i) => {
    items[code] = {
      name, summary, icon: 'icons/' + code + '.png',
      destinations: {
        'ios-main': { store: 'appstore', id: String(999999999900 + i), market: 'cn' },
        'android-main': { store: 'googleplay', id: 'invalid.fixture.' + code, market: 'us' }
      }
    };
  });
  const games = { category: 'game', items: ['pairs','spark','racing','wave','orchard'] };
  const apps = { category: 'app', items: ['todo','days','timer'] };
  const views = {
    'orchard/ios-main': [games, apps],
    'orchard/android-main': [games, apps],
    'todo/ios-main': [apps, games],
    'todo/android-main': [apps, games],
  };
  return {
    source: 'orchard', channel: 'ios-main',
    pointer: { schema: 1, version: 'r1', blockedSources: [], blockedItems: [] },
    catalog: { schema: 1, version: 'r1', developer: '小岛工作室', feedback: 'studio@example.invalid', views, items }
  };
}

function icon(product) {
  const [, , , a, b, paths] = product;
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="128" height="128">' +
    '<linearGradient id="c" x2=".3" y2="1"><stop stop-color="' + a + '"/><stop offset="1" stop-color="' + b +
    '"/></linearGradient><rect width="100" height="100" fill="url(#c)"/>' + paths + '</svg>';
}

async function serve({ preview = false, handler } = {}) {
  const state = data();
  const requests = [];
  const server = createServer((request, response) => {
    if (!request.url.startsWith('/v1/')) {
      if (handler) return handler(request, response);
      response.writeHead(404).end();
      return;
    }
    const resource = request.url.split('?')[0].slice('/v1/'.length);
    requests.push(resource);
    const send = (bytes, mime='application/json', status=200) => {
      response.writeHead(status, { 'Content-Type': mime, 'Cache-Control': preview ? 'no-store' : 'public,max-age=3600' });
      response.end(bytes);
    };
    if (resource === 'current.json') {
      if (state.hang) return;
      if (state.offline) return send('offline', 'text/plain', 503);
      return send(JSON.stringify(state.pointer));
    }
    if (resource === 'releases/' + state.pointer.version + '/catalog.json') return send(JSON.stringify(state.catalog));
    const art = products.find(([code]) => resource === 'releases/' + state.pointer.version + '/icons/' + code + '.png' ||
      resource === 'icons/' + code + '.png');
    if (art) return send(icon(art), 'image/svg+xml');
    const file = resource || 'index.html';
    const mime = { 'index.html': 'text/html', 'app.js':'text/javascript', 'style.css':'text/css' };
    if (preview && file === 'app.js') {
      const setup = 'const launch = new URLSearchParams(location.hash.slice(1));' +
        'window.__APP_SHELF_PREVIEW__ = ' + JSON.stringify(state) + ';' +
        'window.__APP_SHELF_PREVIEW__.source = launch.get("s");' +
        'window.__APP_SHELF_PREVIEW__.channel = launch.get("c");\n';
      return send(setup + readFileSync(path.join(assets,file),'utf8'), mime[file] + '; charset=utf-8');
    }
    if (Object.hasOwn(mime, file)) return send(readFileSync(path.join(assets, file)), mime[file] + '; charset=utf-8');
    send('missing', 'text/plain', 404);
  });
  await new Promise(resolve => server.listen(0,'127.0.0.1',resolve));
  const base = 'http://127.0.0.1:' + server.address().port + '/v1/';
  return { base, state, requests, stop: () => { server.close(); server.closeAllConnections(); } };
}

module.exports = { data, serve };
