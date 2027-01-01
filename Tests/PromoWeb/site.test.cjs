// Run with Playwright on NODE_PATH: node --test Tests/PromoWeb/site.test.cjs
// Set PROMO_SCREENSHOTS to an external directory to keep visual test captures.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { chromium } = require('playwright');
const { serve } = require('./fixture.cjs');

let browser;
before(async () => {
  browser = await chromium.launch({ channel: process.env.PROMO_BROWSER || 'chrome' });
});
after(async () => { await browser?.close(); });

const ios = '#s=orchard&c=ios-main&p=menu';
const android = '#s=todo&c=android-main&p=profile';

async function setup(t, { width = 390, height = 844, colorScheme = 'light', preview = false } = {}) {
  const server = await serve({ preview });
  const page = await browser.newPage({ viewport: { width, height }, colorScheme, reducedMotion: 'reduce' });
  page.setDefaultTimeout(4000);
  const errors = [];
  const navigations = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', event => {
    if (['error', 'warning'].includes(event.type()) && !event.text().startsWith('Failed to load resource:')) {
      errors.push(event.text());
    }
  });
  // Never contact a real store. A successful user tap visits this simulated page.
  await page.route('**/*', route => {
    const url = route.request().url();
    if (url.startsWith(server.base)) return route.continue();
    navigations.push(url);
    return route.fulfill({ contentType: 'text/html', body: '<title>Store fixture</title>' });
  });
  t.after(async () => {
    await page.close();
    server.stop();
    assert.deepEqual(errors, []);
    assert.deepEqual(navigations, []);
  });
  const ready = async () => page.locator('main[aria-busy=false]').waitFor();
  async function open(hash = ios) {
    await page.goto(server.base + hash);
    await ready();
  }
  async function capture(name) {
    if (!process.env.PROMO_SCREENSHOTS) return;
    await page.screenshot({ path: path.join(process.env.PROMO_SCREENSHOTS, name + '.png'), animations: 'disabled' });
  }
  const visible = (group = 'main') => page.locator(group + ' li:visible h3').allTextContents();
  return { ...server, page, open, capture, visible, ready, navigations };
}

test('mobile cards, keyboard jump, first three, expand and collapse', async t => {
  const { open, base, page, capture, visible } = await setup(t, { height: 680 });
  await open();
  assert.equal(page.url(), base + ios);
  assert.equal(await page.title(), '更多作品');
  assert.equal(await page.locator('#developer').textContent(), '小岛工作室');
  assert.equal(await page.locator('#feedback').getAttribute('href'), 'mailto:studio@example.invalid');
  assert.deepEqual(await visible(), ['麻薯连连看','星狐弹弹','逐风卡丁','LessDo','365 Till','Refocus']);
  await page.locator('.expand').press('Enter');
  assert.deepEqual(await visible('#game'), ['麻薯连连看','星狐弹弹','逐风卡丁','泡泡星战']);
  await page.locator('nav [aria-controls=app]').press('Space');
  assert.equal(await page.evaluate(() => document.activeElement.id), 'app');
  assert.ok(await page.evaluate(() => scrollY > 0));
  await capture('expanded');
  await page.locator('.expand').click();
  assert.equal((await visible('#game')).length, 3);
  assert.equal(await page.locator('.expand').getAttribute('aria-expanded'), 'false');
});

test('mobile, landscape, large text, desktop, light and dark, 44px hit targets', async t => {
  for (const [width,height,mode,size] of [
    [390,870,'light',100], [280,756,'light',100], [320,680,'dark',100], [320,680,'dark',180],
    [430,890,'dark',100], [844,390,'light',100], [1100,800,'light',100]
  ]) {
    const { page, open, capture } = await setup(t, { width, height, colorScheme: mode });
    await open();
    await page.evaluate(percent => { document.documentElement.style.fontSize = percent + '%'; }, size);
    // Cards below the collapsed fold are intentionally lazy until expansion.
    await page.waitForFunction(() => [...document.images].every(image =>
      !image.offsetWidth || (image.complete && image.naturalWidth)));
    const layout = await page.evaluate(() => ({
      width: document.documentElement.scrollWidth,
      font: getComputedStyle(document.documentElement).fontSize,
      issue: [...document.querySelectorAll('button,a')].filter(node => {
        const rect = node.getBoundingClientRect();
        return rect.width && (rect.width < 44 || rect.height < 44 || rect.right > innerWidth);
      }).map(node => node.outerHTML),
      overlap: [...document.querySelectorAll('li:has(h3)')].filter(row => {
        const copy = row.querySelector('h3').parentNode.getBoundingClientRect();
        const button = row.querySelector('button').getBoundingClientRect();
        return copy.right > button.left && copy.bottom > button.top;
      }).length
    }));
    assert.equal(layout.width, width);
    assert.equal(parseFloat(layout.font), size * 16 / 100);
    assert.equal(layout.overlap, 0);
    assert.deepEqual(layout.issue, []);
    await capture('layout-' + width + '-' + size);
  }
});

test('a click on an already blocked item is rejected, fourth item takes the vacant slot', async t => {
  const { state, open, page, visible, requests, capture } = await setup(t);
  await open();
  state.pointer.blockedItems.push('spark/ios-main');
  await page.locator('[data-code=spark] button').click();
  await page.getByText('作品列表有更新，请重新选择').waitFor();
  assert.deepEqual(await visible('#game'), ['麻薯连连看','逐风卡丁','泡泡星战']);
  assert.equal(requests.filter(url => url === 'current.json').length, 2);
  await capture('fresh');
  state.pointer.blockedSources.push('orchard/ios-main');
  await page.locator('.visit').first().click();
  await page.getByText('当前作品页暂不可用').waitFor();
  assert.deepEqual(await visible(), []);
});

test('a new release requires another click, only normalized App Store campaign parameters can leave', async t => {
  const { open, state, page, navigations } = await setup(t);
  const events = [];
  page.on('request', request => {
    if (request.url().endsWith('/events')) events.push(request.postDataJSON());
  });
  await open();
  state.catalog.version = state.pointer.version = 'r2';
  state.catalog.items.pairs.destinations['ios-main'].campaign = {pt:'123',ct:'game_1-2',mt:'8'};
  const button = page.locator('[data-code=pairs] button');
  await button.click();
  await page.getByText('作品列表有更新，请重新选择').waitFor();
  assert.deepEqual(navigations, []);
  await button.click();
  await page.waitForURL('https://apps.apple.com/**');
  assert.equal(navigations.shift(), 'https://apps.apple.com/cn/app/id999999999901?pt=123&ct=game_1-2&mt=8');
  assert.deepEqual(events, [
    {key: 'orchard/ios-main', target: ''},
    {key: 'orchard/ios-main', target: 'pairs'}
  ]);
});

test('Play Store navigation and history return keep the opened category and scroll position', async t => {
  const { open, page, navigations, visible, ready, capture } = await setup(t, { height: 550, colorScheme: 'dark' });
  await open(android);
  assert.deepEqual(await visible(), ['365 Till','Refocus','麻薯连连看','星狐弹弹','逐风卡丁']);
  await capture('android');
  await page.locator('.expand').click();
  const last = page.locator('[data-code=orchard] button');
  await last.scrollIntoViewIfNeeded();
  const y = await page.evaluate(() => scrollY);
  assert.ok(y > 0);
  await last.click();
  await page.waitForURL('https://play.google.com/**');
  assert.equal(navigations.shift(), 'https://play.google.com/store/apps/details?id=invalid.fixture.orchard');
  await page.goBack();
  await ready();
  assert.equal((await visible('#game')).length, 5);
  assert.ok(Math.abs((await page.evaluate(() => scrollY)) - y) <= 1);
});

test('unknown source, malformed or extra parameters, missing profile and disabled entry stay closed', async t => {
  const { page, open, visible, state, requests } = await setup(t);
  for (const route of ['', ios + '&url=https://example.invalid', ios + '&s=todo',
    '#s=..%2Fprivate&c=ios-main&p=menu', '#s=todo&c=nope&p=menu',
    '#s=todo&c=ios-main', '#s=todo&c=ios-main&p=other', '?url=extra' + ios]) {
    await open(route);
    await page.getByText('无法识别此入口').waitFor();
    assert.deepEqual(await visible(), []);
  }
  assert.ok(!requests.includes('current.json'));
  await open('#s=unknown&c=ios-main&p=home');
  await page.getByText('当前作品页暂不可用').waitFor();
  state.pointer.blockedSources.push('orchard/ios-main');
  await open();
  await page.getByText('当前作品页暂不可用').waitFor();
  assert.deepEqual(await visible(), []);
});

test('text-only rendering, no script injection, unsuitable stores, unsafe icons, duplicates and empty shelves', async t => {
  const { page, open, visible, state, capture } = await setup(t);
  const items = state.catalog.items;
  items.pairs.name = '<b>甜点</b>';
  items.pairs.summary = '<img src=x onerror=alert(1)>';
  state.catalog.feedback = 'javascript:alert(1)';
  items.spark.destinations['ios-main'].id = '123456?url=bad';
  items.racing.icon = 'icons/../../private.png';
  items.wave.destinations['ios-main'].id = items.pairs.destinations['ios-main'].id;
  delete items.todo.destinations['ios-main'];
  items.days.destinations['ios-main'].store = 'googleplay';
  items.timer.destinations['ios-main'].campaign = {pt:'1',ct:'a?redirect=b',mt:'8'};
  await open();
  assert.deepEqual(await visible(), ['<b>甜点</b>']);
  assert.equal(await page.locator('li b, li p img, nav:visible, #feedback:visible').count(), 0);
  state.pointer.blockedItems.push('pairs/ios-main','wave/ios-main');
  await page.locator('.visit').click();
  await page.getByText('暂时没有适合当前设备的作品').waitFor();
  assert.deepEqual(await visible(), []);
  await capture('empty');
});

test('unavailable click verification, retry, page restore and invalid pointer never reuse stale links', async t => {
  const { page, open, state, visible, capture } = await setup(t);
  await open();
  state.offline = true;
  await page.locator('.visit').first().click();
  await page.getByText('暂时无法加载作品').waitFor();
  assert.deepEqual(await visible(), []);
  await capture('offline');
  state.offline = false;
  await page.locator('.retry').click();
  await page.locator('.visit').first().waitFor();
  state.pointer.blockedSources.push('orchard/ios-main');
  await page.evaluate(() => dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true })));
  await page.getByText('当前作品页暂不可用').waitFor();
  delete state.pointer.blockedSources;
  await page.locator('.retry').click();
  await page.getByText('作品页需要更新').waitFor();
  assert.deepEqual(await visible(), []);
});

test('request timeout enables retry and missing images fall back to a neutral symbol', async t => {
  const { page, open, state } = await setup(t);
  await page.clock.install();
  await open();
  state.hang = true;
  await page.locator('.visit').first().click();
  await page.clock.fastForward(7100);
  await page.getByText('暂时无法加载作品').waitFor();
  state.hang = false;
  state.catalog.version = state.pointer.version = 'r2';
  state.catalog.items.pairs.icon = 'icons/not-found.png';
  await page.locator('.retry').click();
  await page.locator('[data-code=pairs] .icon svg').waitFor();
});

test('local preview updates without resetting expansion or opening store/mail', async t => {
  const { page, open, visible, state, requests, capture } = await setup(t, { width: 280, height: 630, preview: true });
  await open();
  await page.emulateMedia({ reducedMotion: 'no-preference' });
  await page.locator('.expand').click();
  state.catalog.views['orchard/ios-main'][0].items.reverse();
  await page.evaluate(value => window.appShelfRefresh(value), state);
  assert.deepEqual(await visible('#game'), ['泡泡星战','逐风卡丁','星狐弹弹','麻薯连连看']);
  await page.locator('.visit').first().click();
  await page.getByText('预览模式下不会打开商店').waitFor();
  await capture('preview');
  await page.locator('#feedback').click();
  await page.getByText('预览模式下不会打开邮件').waitFor();
  await page.evaluate(value => window.appShelfRefresh({ ...value, source: 'todo' }), state);
  assert.equal((await visible('#game')).length, 3);
  assert.ok(!requests.includes('current.json'));
});
