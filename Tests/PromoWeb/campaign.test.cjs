// Same Playwright installation as site.test.cjs. No public website or user account is involved.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

const template = readFileSync(path.join(__dirname, '../../Sources/AppShelf/CampaignResources/preview.html'), 'utf8');
const titles = ['小红书', '哔哩哔哩', 'X', 'Facebook', '抖音', '快手', 'YouTube'];
let browser;
before(async () => { browser = await chromium.launch({ channel: process.env.PROMO_BROWSER || 'chrome' }); });
after(async () => { await browser.close(); });

async function preview(t, { width, height, legacy = false }) {
  const page = await browser.newPage({ viewport: { width, height }, reducedMotion: 'reduce' });
  const errors = [];
  page.setDefaultTimeout(3000);
  page.on('pageerror', error => errors.push(error.message));
  t.after(async () => { await page.close(); assert.deepEqual(errors, []); });
  const tracks = titles.slice(0, legacy ? 3 : 7).map((title, i) => ({
    title, english: [2, 3, 6].includes(i), ratio: !i ? '3:4' : i < 3 ? '16:9' : '9:16',
    chapters: legacy ? [] : ['First', 'Second', 'Third', 'Fourth']
  }));
  const posts = Object.fromEntries(tracks.map(({title}) => [title, title + ' <draft>\n\n#Palette']));
  const payload = { name: '样片 · Palette', posts, tracks, slides: legacy ? 3 : 4, seconds: legacy ? 12 : 18 };
  await page.route('**/*', route => {
    const url = new URL(route.request().url());
    if (url.origin !== 'https://preview.invalid') {
      errors.push('Unexpected external request ' + url.href);
      return route.abort();
    }
    if (url.pathname === '/') {
      return route.fulfill({ contentType: 'text/html', body: template.replace('__PAYLOAD__', JSON.stringify(payload)) });
    }
    if (url.pathname.endsWith('.png')) {
      return route.fulfill({ contentType: 'image/svg+xml', body: '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="30"/>' });
    }
    return route.fulfill({ status: 204 });
  });
  await page.addInitScript(() => {
    HTMLMediaElement.prototype.play = async function () { window.requestedTime = this.currentTime; };
    Object.defineProperty(navigator, 'clipboard', { value: { writeText: async text => { window.copied = text; } } });
  });
  await page.goto('https://preview.invalid/');
  return { page, tracks, posts };
}

test('seven tracks retain their own language, ratio, media paths, text and chapter selection', async t => {
  const { page, tracks, posts } = await preview(t, { width: 1280, height: 850 });
  assert.deepEqual(await page.locator('#platforms button').allTextContents(), titles);
  for (const { title, english, ratio } of tracks) {
    await page.locator('#platforms').getByText(title, { exact: true }).click();
    assert.equal(await page.locator('#film').getAttribute('src'), title + '/clip.mp4');
    assert.equal(await page.locator('#dimensions').textContent(), ratio + ' · MP4');
    assert.equal(await page.locator('#post').getAttribute('lang'), english ? 'en' : 'zh-Hans');
    assert.equal(await page.locator('#post .title').textContent(), title + ' <draft>');
    await page.locator('#copy').click();
    assert.equal(await page.evaluate(() => window.copied), posts[title]);
    await page.locator('.pick').nth(3).click();
    assert.equal(await page.locator('#save').getAttribute('href'), title + '/slide-03.png');
    assert.equal(await page.locator('#chapter').textContent(), 'Third');
    assert.equal(await page.locator('#film').isVisible(), false);
    await page.keyboard.press('ArrowRight');
    assert.equal(await page.locator('#zoom').getAttribute('href'), title + '/slide-04.png');
    await page.locator('#play').click();
    await page.locator('#chapters button').nth(2).click();
    assert.equal(await page.evaluate(() => window.requestedTime), 9.625);
    await page.locator('#chapters button').first().click();
    assert.equal(await page.evaluate(() => window.requestedTime), 0);
    assert.equal(await page.locator('#film').isVisible(), true);
  }
  await page.locator('#platforms button').last().press('ArrowRight');
  assert.equal(await page.locator('#platforms [aria-pressed=true]').textContent(), '小红书');
  assert.equal(await page.evaluate(() => document.getAnimations().length), 0);
});

test('compact screens keep all tracks accessible without horizontal overflow', async t => {
  const { page } = await preview(t, { width: 320, height: 640 });
  for (const width of [320, 390, 769, 1024]) {
    await page.setViewportSize({ width, height: 740 });
    for (const tab of await page.locator('#platforms button').all()) {
      await tab.click();
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width);
      assert.ok(await tab.evaluate(node => node.scrollWidth <= node.clientWidth));
    }
  }
});

test('a local or historical film only shows exported stills and omits unrecorded chapters', async t => {
  const { page } = await preview(t, { width: 390, height: 844, legacy: true });
  assert.deepEqual(await page.locator('#platforms button').allTextContents(), titles.slice(0, 3));
  assert.equal(await page.locator('#selection').textContent(), '视频 · 12 秒');
  assert.equal(await page.locator('#chapters').isVisible(), false);
  assert.equal(await page.locator('.pick').count(), 4);
  await page.locator('.pick').last().click();
  assert.equal(await page.locator('#selection').textContent(), '配图 3 / 3');
});
