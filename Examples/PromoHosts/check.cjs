const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const path = require('node:path');
const { start } = require('./serve.cjs');
const { readFileSync } = require('node:fs');
const offline = process.argv.includes('--offline');

async function check() {
  const site = await start();
  let browser;
  try {
    browser = await chromium.launch(process.env.BROWSER_CHANNEL ? { channel: process.env.BROWSER_CHANNEL } : {});
    const page = await browser.newPage({ viewport: { width: 950, height: 860 } });
    page.setDefaultTimeout(6500);
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.route('**/*', route => {
      const url = new URL(route.request().url());
      if (offline && url.href === site.url) return route.fulfill({
        contentType: 'text/html; charset=utf-8',
        body: readFileSync(path.resolve(__dirname, '../../dist/更多作品-双入口演示.html'))
      });
      if (!offline && url.origin === new URL(site.url).origin) return route.continue();
      errors.push('External request ' + url.href);
      return route.abort();
    });
    await page.goto(site.url);
    assert.equal(site.requests.length, 0, 'no H5 requests at startup');
    await page.locator('#harvest').click({ clickCount: 2 });
    await page.locator('#draft').fill('带上笔记本');
    const capture = async name => {
      if (process.env.PREVIEW_DIR) {
        await page.waitForTimeout(400);
        await page.screenshot({ path: path.join(process.env.PREVIEW_DIR, name + '.png'), fullPage: true });
      }
    };
    await capture('hosts');
    const addresses = new Map();
    for (const channel of ['ios-main', 'android-main']) {
      await page.locator('[data-channel="' + channel + '"]').click();
      for (const expanded of [false, true]) {
        if (expanded) await page.locator('#new').click();
        for (const [source, position, expected] of [
          ['orchard', 'menu', ['麻薯连连看', 'LessDo', '365 Till']],
          ['lessdo', 'home', ['365 Till', '果园蛇蛇', '麻薯连连看']]
        ]) {
          await page.locator('[data-source="' + source + '"]').click();
          const frame = page.frameLocator('iframe');
          await frame.locator('main h3').first().waitFor();
          const address = offline ? await frame.locator('body').getAttribute('data-entry') :
              await page.locator('iframe').getAttribute('src');
          assert.equal(address, '../v1/#s=' + source + '&c=' + channel + '&p=' + position);
          const key = source + '/' + channel;
          if (expanded) assert.equal(addresses.get(key), address);
          else addresses.set(key, address);
          if (expanded) expected.splice(source === 'orchard' ? 1 : 3, 0, '星狐弹弹');
          assert.deepEqual(await frame.locator('main h3').allTextContents(), expected);
          if (expanded && channel === 'ios-main') await capture(source);
          await frame.locator('main img').first().evaluate(img => img.decode());
          await frame.locator('.visit').first().click();
          assert.match(await frame.locator('#notice').textContent(), /预览/);
          await page.locator('#back').click();
          await page.locator('iframe').waitFor({ state: 'detached' });
          assert.equal(await page.locator('#score').textContent(), '2');
          assert.equal(await page.locator('#draft').inputValue(), '带上笔记本');
          assert.equal(page.url(), site.url);
        }
        if (expanded) await page.locator('#new').click();
      }
      await page.setViewportSize({ width: 340, height: 660 });
      await page.emulateMedia({ reducedMotion: 'reduce' });
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
    }
    assert.deepEqual(errors, []);
    console.log((offline ? '离线 ' : '') + 'PASS · 两宿主 × 两渠道 × 新品加入前后，8 次打开、返回、进度保留与跳转拦截');
  } finally {
    if (browser) await browser.close();
    site.stop();
  }
}
check().catch(error => { console.error(error); process.exitCode = 1; });
