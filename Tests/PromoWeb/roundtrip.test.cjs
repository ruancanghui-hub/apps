// Local browser → production Python origin → anonymous event aggregation.
// Set PROMO_PACKAGE to the unpacked release directory to test the deployment artifact.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { chromium } = require('playwright');
const { randomBytes } = require('node:crypto');
const { mkdtempSync, writeFileSync, cpSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join, resolve } = require('node:path');
const { spawn } = require('node:child_process');
const { once } = require('node:events');

test('iOS A ↔ B, authenticated metrics and old-page revocation', {timeout: 90000}, async t => {
  const dir = mkdtempSync(join(tmpdir(), 'shelf-traffic-'));
  const root = join(dir, 'v1');
  const pkg = process.env.PROMO_PACKAGE;
  const site = pkg ? join(pkg, 'v1') : resolve(__dirname, '../../Sources/AppShelf/PromoSite');
  const origin = pkg ? join(pkg, 'promo_origin.py') : resolve(__dirname, '../../script/promo_origin.py');
  cpSync(site, root, {recursive: true});
  const key = randomBytes(32).toString('hex');
  const auth = {Authorization: 'Bearer ' + key};
  const token = join(dir, 'token');
  writeFileSync(token, key, {mode: 0o600});
  const server = spawn('python3', ['-I', '-B', '-u', origin, '--root', root, '--token-file', token, '--port', '0']);
  let browser;
  t.after(async () => {
    await browser?.close();
    if (server.exitCode === null && server.signalCode === null) {
      const end = once(server, 'exit');
      server.kill();
      await end;
    }
    rmSync(dir, {recursive: true});
  });
  const line = String((await once(server.stdout, 'data'))[0]);
  const base = line.match(/http:\/\/127\.0\.0\.1:\d+\/v1\//)?.[0];
  assert.ok(base);
  assert.equal((await fetch(base + 'metrics')).status, 401);
  const put = async (path, data, etag) => {
    const result = await fetch(base + path, {
      method: 'PUT', headers: {...auth, ...(etag ? {'If-Match': etag} : {'If-None-Match': '*'})},
      body: Buffer.isBuffer(data) ? data : JSON.stringify(data)
    });
    assert.equal(result.status, etag ? 204 : 201);
  };
  const catalog = {schema:1, version:'pilot', developer:'本机试点', feedback:'', items:{}, views:{}};
  const pointer = {schema:1, version:'pilot', blockedSources:[], blockedItems:[]};
  const ids = {alpha:'99999999991', beta:'99999999992'};
  const pair = [['alpha','beta'],['beta','alpha']];
  for (const [a,b] of pair) {
    const icon = 'icons/' + a + '.png';
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64');
    await put('releases/pilot/' + icon, png);
    catalog.items[a] = {name:a, summary:'本机测试作品', icon,
      destinations:{'ios-main':{store:'appstore', market:'cn', id:ids[a]}}};
    catalog.views[a + '/ios-main'] = [{category:'app', items:[b]}];
  }
  await put('releases/pilot/catalog.json', catalog);
  await put('current.json', pointer);
  const etag = (await fetch(base + 'current.json')).headers.get('ETag');
  assert.ok(etag);
  browser = await chromium.launch({channel:process.env.PROMO_BROWSER || 'chrome'});
  const page = await browser.newPage({viewport:{width:390,height:844}, reducedMotion:'reduce'});
  const navigation = [];
  await page.route('**/*', route => {
    if (route.request().url().startsWith(base)) return route.continue();
    navigation.push(route.request().url());
    return route.fulfill({contentType:'text/html', body:'<title>Simulated Store</title>'});
  });
  async function open(source, target) {
    const recorded = page.waitForResponse(r => r.url() === base + 'events' && r.status() === 204);
    await page.goto(base + '#s=' + source + '&c=ios-main&p=home');
    await page.locator('main[aria-busy=false]').waitFor();
    await recorded;
    assert.deepEqual(await page.locator('main h3').allTextContents(), [target]);
  }
  for (const [a,b] of pair) {
    await open(a,b);
    await page.locator('.visit').click();
    await page.waitForURL('https://apps.apple.com/**');
    assert.deepEqual(navigation.splice(0), ['https://apps.apple.com/cn/app/id' + ids[b]]);
  }
  await open('alpha','beta');
  pointer.blockedItems = ['beta/ios-main'];
  await put('current.json', pointer, etag);
  await page.locator('.visit').click();
  await page.getByText('暂时没有适合当前设备的作品').waitFor();
  assert.deepEqual(navigation, []);
  assert.equal(await page.locator('.visit').count(), 0);
  const response = await fetch(base + 'metrics', {headers:auth});
  assert.equal(response.status, 200);
  const rows = await response.json();
  const totals = Object.fromEntries(rows.map(r => [r.source + ':' + r.target, r.total]));
  assert.deepEqual(totals, {'alpha/ios-main:':2, 'alpha/ios-main:beta':1, 'beta/ios-main:':1, 'beta/ios-main:alpha':1});
});

