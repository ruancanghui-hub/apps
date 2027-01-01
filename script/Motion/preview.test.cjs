// NODE_PATH=<Playwright node_modules> node --test script/Motion/preview.test.cjs
// The test only reads the earlier exported films. Scratch pages live in .build/.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { chromium } = require('playwright');
const { readdirSync, readFileSync, writeFileSync, mkdirSync, existsSync, symlinkSync, mkdtempSync, rmSync } = require('node:fs');
const { join, resolve } = require('node:path');
const { pathToFileURL } = require('node:url');

const root = resolve(__dirname, '../..');
const assets = join(root, 'dist/推广素材');
const prior = process.env.MOTION_FIXTURE || (existsSync(assets) &&
    readdirSync(assets).filter(n=>n.includes('-交互短片')).map(n=>join(assets,n)).find(p=>existsSync(join(p,'同屏.mp4'))));
const names = ['抖音','Facebook','快手','YouTube'];

const capture = process.env.MOTION_CAPTURE === '1';
let browser, fixture, pageURL, data;
const final = process.env.MOTION_EXPORT;
before(async () => {
  const build = join(root, '.build');
  mkdirSync(build, { recursive:true });
  fixture = mkdtempSync(join(build, 'screening-'));
  if (final) {
    const file = join(final, 'index.html');
    const match = readFileSync(file,'utf8').match(/<script type="application\/json" id="paper-data">([\s\S]*?)<\/script>/);
    data = JSON.parse(match[1]);
    pageURL = pathToFileURL(file).href;
  } else {
    const template = readFileSync(join(root, 'Sources/AppShelf/CampaignResources/MotionPreview.html'),'utf8');
    assert.equal(template.split('__MOTION_DATA__').length, 2);
    assert.ok(prior, '请设置 MOTION_EXPORT 指向一个已导出的交互短片目录');
    data = names.map(name => {
      const source = join(prior, name);
      symlinkSync(source, join(fixture, name), 'dir');
      const [title,...paragraphs] = readFileSync(join(source,'文案.txt'),'utf8').trim().split('\n\n');
      const script = JSON.parse(readFileSync(join(source,'分镜.json'),'utf8'));
      return { name,brand:script.brand,title,body:paragraphs.join('\n\n'),chapters:script.chapters };
    });
    symlinkSync(join(prior, '同屏.mp4'), join(fixture, '同屏.mp4'));
    const file = join(fixture,'index.html');
    const json = JSON.stringify(data).replaceAll('<','\\u003c');
    writeFileSync(file,template.replace('__MOTION_DATA__', () => json));
    pageURL = pathToFileURL(file).href;
  }
  if (capture) console.log(fixture);
  browser = await chromium.launch({channel:'chrome',args:['--mute-audio']});
});
after(async () => {
  await browser?.close();
  if (!capture && fixture && existsSync(fixture)) rmSync(fixture,{recursive:true,force:true});
});

async function setup(t, width=1440,height=900) {
  const page = await browser.newPage({viewport:{width,height},reducedMotion:'reduce',offline:true});
  page.setDefaultTimeout(7000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('request', req => { if (/^https?:/.test(req.url())) errors.push(req.url()); });
  page.on('console', msg => { if (msg.type()==='error') errors.push(msg.text()); });
  await page.addInitScript(() => Object.defineProperty(navigator,'clipboard',{
    value:{writeText: async text => { window.clip = text; }}
  }));
  t.after(async () => { await page.close(); assert.deepEqual(errors,[]); });
  await page.goto(pageURL);
  await page.waitForFunction(() => document.querySelector('#film').readyState >= 1);
  return page;
}
async function photo(page,name) {
  if (!capture) return;
  await page.evaluate(() => Promise.all([...document.images].filter(i => i.src).map(i=>i.decode())));
  await page.screenshot({ path:join(fixture,name+'.jpg'),quality:88,fullPage:true });
}
test('offline player follows the selected film and the exact times of its four scenes', async t => {
  const p = await setup(t);
  assert.deepEqual(await p.locator('#tracks button').allTextContents(),names);
  assert.equal(await p.locator('#brandName').textContent(),data[0].brand);
  if (final) for(const cut of data){
    const folder=join(final, cut.name);
    assert.equal(readFileSync(join(folder,'文案.txt'),'utf8'),[cut.title,cut.body].join('\n\n'));
    assert.deepEqual(JSON.parse(readFileSync(join(folder,'分镜.json'),'utf8')).chapters.map(c=>c.time),
                     cut.chapters.map(c=>c.time));
  }
  const film = p.locator('#film');
  assert.equal(await film.evaluate(v=>v.paused), true);
  assert.equal(await film.getAttribute('poster'), '抖音/slide-01.png');
  await photo(p,'opening');
  await p.locator('#mute').click();
  await p.locator('#screen').click();
  await p.waitForFunction(()=>document.querySelector('#film').currentTime > .1);
  await p.locator('#toggle').click();
  for (const [i, item] of data.entries()) {
    await p.locator('#tracks button').nth(i).click();
    assert.equal(await film.getAttribute('src'),item.name+'/clip.mp4');
    assert.equal(await p.locator('h1').textContent(), item.title);
    await p.locator('#copy').click();
    assert.equal(await p.evaluate(()=>window.clip),[item.title,item.body].join('\n\n'));
    await p.waitForFunction(()=>document.querySelector('#film').readyState>=1);
    assert.equal(await film.evaluate(v=>v.muted),true);
    const start = item.chapters[2].time;
    await p.locator('.still').nth(2).click();
    await p.waitForFunction(n=>{const v=document.querySelector('#film');return !v.paused && v.currentTime>n;}, start);
    await p.locator('#toggle').click();
    assert.equal(await p.locator('#chapter').textContent(), item.chapters[2].title);
    await p.locator('#zoom').click();
    assert.equal(await p.locator('#large').getAttribute('src'),item.name+'/slide-03.png');
    await p.locator('#next').click();
    assert.equal(await p.locator('#large').getAttribute('src'),item.name+'/slide-04.png');
    if (!i) await photo(p,'still');
    await p.locator('#large').click();
    assert.equal(await p.locator('#poster.zoomed').count(),1);
    await p.keyboard.press('ArrowLeft');
    await p.keyboard.press('Escape');
    assert.equal(await p.locator('dialog').isVisible(),false);
  }
  await p.locator('#expand').click();
  await p.waitForFunction(()=>!!document.fullscreenElement || !!document.querySelector('#player.fallback'));
  await p.locator('#expand').click();
  await p.waitForFunction(()=>!document.fullscreenElement && !document.querySelector('#player.fallback'));
  await p.locator('#compare').click();
  await p.waitForFunction(()=>{const v=document.querySelector('#multiview'); return !v.paused && v.readyState>=2;});
  assert.equal(await p.locator('#multiview').getAttribute('src'),'同屏.mp4');
  assert.equal(await film.evaluate(v=>v.paused),true);
  if (capture) await photo(p,'comparison');
  await p.locator('#close').click();
  await p.waitForFunction(()=>document.querySelector('#multiview').paused);
});
test('full controls, poster and copy remain on the page across narrow, wide and short screens', async t => {
  const p = await setup(t);
  for (const [w,h,i] of [[1280,768,1],[1024,768,3],[820,820,0],[390,844,2],[320,640,1],[844,390,0]]) {
    await p.setViewportSize({width:w,height:h});
    await p.locator('#tracks button').nth(i).click();
    await p.evaluate(()=>window.scrollTo(0,0));
    assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth),w);
    assert.equal(await p.locator('.still').count(),4);
    const rect=await p.locator('#screen').boundingBox();
    assert.ok(Math.abs(rect.width/rect.height - 9/16) < .01);
    assert.ok(rect.width>=240,'poster width '+rect.width+' at '+w+'×'+h);
    await photo(p,'layout-'+w);
    if (w === 390) {
      await p.locator('.still').last().click();
      await p.waitForFunction(()=>document.querySelector('#film').currentTime > 0);
      const showing = await p.locator('#player').boundingBox();
      assert.ok(showing.y >= -1 && showing.y + showing.height <= h+1);
      await p.locator('#toggle').click();
    }
  }
  assert.equal(await p.evaluate(()=>document.getAnimations().length),0);
});
