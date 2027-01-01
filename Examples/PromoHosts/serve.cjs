// Run from the repository. This loopback-only demo shares the H5 team's fixture
// and always enables preview mode, including when /v1/ is opened directly.
const { readFileSync } = require('node:fs');
const path = require('node:path');
const { serve } = require('../../Tests/PromoWeb/fixture.cjs');

async function start() {
  const site = await serve({
    preview: true,
    handler(request, response) {
      const files = new Map([
        ['/hosts/', ['index.html', 'text/html']],
        ['/hosts/host.css', ['host.css', 'text/css']],
        ['/hosts/host.js', ['host.js', 'text/javascript']]
      ]);
      const route = files.get(request.url);
      if (!route) return response.writeHead(404).end();
      const [file, type] = route;
      response.writeHead(200, {
        'Content-Type': type + '; charset=utf-8',
        'Content-Security-Policy': "default-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        'Cache-Control': 'no-store'
      });
      response.end(readFileSync(path.join(__dirname, file)));
    }
  });

  const { catalog } = site.state;
  catalog.items.lessdo = catalog.items.todo;
  delete catalog.items.todo;
  catalog.views = {};
  for (const channel of ['ios-main', 'android-main']) {
    catalog.views['orchard/' + channel] = [
      { category: 'game', items: ['pairs'] },
      { category: 'app', items: ['lessdo', 'days'] }
    ];
    catalog.views['lessdo/' + channel] = [
      { category: 'app', items: ['days'] },
      { category: 'game', items: ['orchard', 'pairs'] }
    ];
  }
  return { base: site.base, state: site.state, url: new URL('../hosts/', site.base).href, stop: site.stop, requests: site.requests };
}

module.exports = { start };
if (require.main === module) {
  start().then(({ url, stop }) => {
    console.log('浏览器打开 ' + url + ' 体验双入口。按 Ctrl+C 结束。');
    process.once('SIGINT', stop);
    process.once('SIGTERM', stop);
  });
}
