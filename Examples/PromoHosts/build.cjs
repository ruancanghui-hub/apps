// Assemble the same browser hosts, H5, and virtual release as a portable, offline HTML document.
const { mkdirSync, readFileSync, writeFileSync } = require('node:fs');
const path = require('node:path');
const { start } = require('./serve.cjs');

const load = name => readFileSync(path.resolve(__dirname, name), 'utf8');
const siteFile = name => load('../../Sources/AppShelf/PromoSite/' + name);
const encoded = object => JSON.stringify(object).replaceAll('<', '\\u003c');
const style = css => '<style>' + css + '</style>';
const script = js => '<script>' + js + '</script>';
const policy = `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-src 'self'; form-action 'none'; base-uri 'none'; connect-src 'none'">`;
const replace = (text, needle, value) => {
  if (!(typeof needle === 'string' ? text.includes(needle) : needle.test(text))) throw Error('Missing ' + needle);
  return text.replace(needle, () => value);
};

async function build() {
  const site = await start();
  try {
    const icons = {};
    for (const { icon } of Object.values(site.state.catalog.items)) {
      const response = await fetch(site.base + icon);
      if (!response.ok || response.headers.get('content-type') !== 'image/svg+xml') throw Error(icon);
      icons[icon] = 'data:image/svg+xml;base64,' + Buffer.from(await response.arrayBuffer()).toString('base64');
    }
    const data = site.state;
    data.source = '__DEMO_SOURCE__';
    data.channel = '__DEMO_CHANNEL__';
    data.catalog.feedback = '';
    const intro = 'const icons = ' + encoded(icons) + ';\n' +
        'const demo = window.__APP_SHELF_PREVIEW__ = ' + encoded(data) + ';\n' +
        'const route = demo.source + "/" + demo.channel;\n' +
        'document.body.dataset.entry = "../v1/#s=" + demo.source + "&c=" + demo.channel + "&p=" + (demo.source === "orchard" ? "menu" : "home");\n' +
        'if (__DEMO_ADD__) demo.catalog.views[route].find(group => group.category === "game").items.push("spark");\n';
    const app = replace(siteFile('app.js'), 'image.src = path;', 'image.src = icons[path];');
    let h5 = replace(siteFile('index.html'), /<meta http-equiv="Content-Security-Policy"[^>]+>/, policy);
    h5 = replace(h5, '<link rel="stylesheet" href="style.css">', style(siteFile('style.css')));
    h5 = replace(h5, '<script src="app.js" defer></script>', '');
    h5 = replace(h5, '</body>', script(intro + app) + '</body>');
    let host = replace(load('index.html'), '<meta charset="utf-8">', '<meta charset="utf-8">' + policy);
    host = replace(host, '<link rel="stylesheet" href="host.css">', style(load('host.css')));
    host = replace(host, '<script src="host.js" defer></script>', '');
    host = replace(host, '</body>', script('window.__OFFLINE_HOST_HTML__=' + encoded(h5) + ';\n' + load('host.js')) + '</body>');
    const output = path.resolve(__dirname, '../../dist/更多作品-双入口演示.html');
    mkdirSync(path.dirname(output), { recursive: true });
    writeFileSync(output, host);
    console.log(output);
  } finally {
    site.stop();
  }
}
build().catch(error => { console.error(error); process.exitCode = 1; });
