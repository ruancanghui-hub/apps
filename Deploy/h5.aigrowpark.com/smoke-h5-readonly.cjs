#!/usr/bin/env node
'use strict'
// Usage: node smoke-h5-readonly.cjs --self-test     (offline fixture)
//        node smoke-h5-readonly.cjs --live          (exact public GETs, no redirects)
// No SSH, submitted forms, identity requests, user sessions, or local report files.
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const https = require('node:https')
const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const cli = process.argv.slice(2)
if (cli.length !== 1 || !['--self-test', '--live'].includes(cli[0])) {
  console.error('Use --self-test (offline) or --live (read-only public H5 browser smoke check).')
  process.exit(2)
}
const { chromium } = require(require.resolve('playwright', { paths: [
  __dirname, path.join(os.homedir(), '.cache/codex-runtimes/codex-primary-runtime/dependencies/node')
]}))
const live = cli[0] === '--live'
const host = 'h5.aigrowpark.com'
const origin = 'https://' + host
const digest = data => createHash('sha256').update(data).digest('hex')
const names = Object.freeze({lessdo:'LessDo', orchard:'果园蛇蛇'})
const sha = Object.freeze({
  "/": "774bc471fc62e041373b32182959ad6e0139268f67f9050e949341736781498b",
  "/assets/css/AppNavBar-DAID9I_0.css": "e4255fa03767db8acc1d5a15136cb980df20bbf266fb5c090284c055c1f632ef",
  "/assets/css/AppNavBar-RvjYbJY6.css": "5eb4084b1c0deebb83acb3a0dfd768a9d42179a01568dfe500c99d8cf73c254c",
  "/assets/css/FeedbackView-BFRnrTv6.css": "0a288f4387a99aefe4886898e5364f5482fec1c866355354e0a08a87a9e20a93",
  "/assets/css/FeedbackView-DEu9aLVt.css": "3fc7d1d6e4202d7e908074a0d6b0dbcd33ca57fae917605594f69a50f3bcc8c7",
  "/assets/css/LoginView-CAKvhyMH.css": "e90ad14ef04805d39d896f7dc2c38e0b1f1d38c3ee8378a2657039ae82c721ff",
  "/assets/css/WorkHappyView-C3VSgJ-5.css": "ddd561946345694b136fe288a3af90a1656c1e559cdf632250e5d451299bd4cb",
  "/assets/css/index-gpVkWiGk.css": "3a3c3a66e04befe43bdf1456b51810d61bc47577fd8defbfa9e62f417025a300",
  "/assets/css/index-k32vl-NJ.css": "6e04d55b2d9b6f764dabdede7a2415ea82107173ae3ae98ddbccab69cbde6929",
  "/assets/js/AppNavBar-DuMW0MvW.js": "e83b7241e7001681dc902f193441d2335caca0618e05236e7ca9ba4af3f9169b",
  "/assets/js/AppNavBar-cY3VU6Vn.js": "7ba3bf9d0037f05b84cfa9cdd91eeb68a8595014ea16a3b8e62fe6e59757813d",
  "/assets/js/FeedbackView-Ck5dyYt-.js": "aa05b2004078275c0656f1492c0e3a7cdc01db715a016431e34dfb00ba1d55d5",
  "/assets/js/LoginView-Dj8wbYt3.js": "20e2ea25d9467c999bfae0bd00f8e0cf2880996f4f2e7a876b27750f6901fbf5",
  "/assets/js/WorkHappyView-CMLXAD27.js": "81d6dfa3e711c0fcfbfac55087c20f9e0d8c0f0af199c0eb7efa86b341ef445b",
  "/assets/js/_plugin-vue_export-helper-BMQQWPAP.js": "9a9dd35dbd31c142d13bd1b61c01b8d54eff0f47aadb8bbbe91010af0cd4bd03",
  "/assets/js/http-BpNU1oK_.js": "3898d21d6942fa23ef20b2ec58830554731b4a007e3d0d5479b6761128bd0ff6",
  "/assets/js/http-DgFzTkFR.js": "28b3a91b9740af0dac6f1881d68ff650d485cecb330f376a66279de6489624db",
  "/assets/js/index-C4wfudl2.js": "2b09f10d104057a5313cd9505d0fdb7417c7ab0b4bd24f65df6d4c6936ba34f2",
  "/assets/js/index-D8ABvSej.js": "e990f047a754d47ec246deb84bf6fca94d3f95d1005578e023bac8febe347595",
  "/assets/js/useAuthFlow-DYrsiLXb.js": "eca871fc5ded7ec9731bfbde86bf05b7d269db9984531139e9953935d85a36b5",
  "/assets/js/validate-CJFp0Mmw.js": "99e18bef1e435e8da49aefc0908ee37458eedbf8098a5514682a492f96f4bd6f",
  "/assets/js/validate-OfCJ-JZl.js": "c5bfa08085a4994ca265392dbd9f5c41f712f76cada0aad91ab35e85806c7f23",
  "/assets/js/vue-CL_nEknJ.js": "ea65b26bb87b9dd0c7aa72713f4d317ffa86c7a48cc3239f65f3f322f08bb1f6",
  "/assets/js/vue-Del54ilA.js": "985933220ed03e7810e7bfffe712365bf00e4dbdcee56baa58c41dd2b89eac45",
  "/assets/js/index-CVFoUn8u.js": "125a80d9f8ae01b1d778e6a1bb69600911cf41c7c7d97851e8153464e4d47ca9",
  "/assets/js/FeedbackView-MB-Pj9Bc.js": "c5ac993da3939e5a15211f75d7357ba88b33386c24bde74dd9f9e9ccea2ea44a"
})
const expectedOld = '/assets/js/index-D8ABvSej.js', expectedNew = '/assets/js/index-CVFoUn8u.js'
const oldCSS = '/assets/css/index-k32vl-NJ.css', newCSS = '/assets/css/index-gpVkWiGk.css'
const tests = [
  ...Object.keys(names).flatMap(app=>['zh','en'].map(lang=>({app,lang,hash:'#/feedback?app='+app+'&lang='+lang}))),
  {hash:'#/feedback', title:'意见与建议', selector:'.feedback-page textarea'},
  {hash:'#/feedback?lang=en', title:'Feedback', selector:'.feedback-page textarea'},
  {hash:'#/auth/login?client_id=cvnivo&lang=zh',title:'登录',selector:'input[type="email"]',login:true},
  {hash:'#/workhappy?client_id=workhappy&lang=zh',title:'打工小账本 · 每一秒都在进账',selector:'.wh .point-title',work:true},
]
const report = { mode: live ? 'LIVE' : 'OFFLINE-FIXTURE', site: origin, at:new Date().toISOString(),
  result:'FAIL', checks:[], blocked:0, deniedWrites:0, network:{publicGET:0,lookups:0}, unexpected:[] }
const seen = new Map()
const assetKind = key => key.endsWith('.css') ? 'text/css' : key.endsWith('.js') ? 'application/javascript' : key==='/' ? 'text/html' : 'application/json'
const readLookup = code => '/api/feedback/app?app='+code
const permitted = (method, raw, test, resourceType, mainFrame) => {
  if(method !== 'GET' || !mainFrame) return null
  const url = new URL(raw)
  if(url.origin !== origin || url.username || url.password) return null
  const key = url.pathname + url.search
  if(key === '/') return resourceType === 'document' ? '/' : null
  if(test.app && key === readLookup(test.app) && resourceType === 'fetch') return key
  if(!Object.hasOwn(sha,key) || !['script','stylesheet','other'].includes(resourceType)) return null
  return key
}
function verifyFirewall() {
  const a=tests[0], other=tests.at(-1)
  const deny = (method,raw,t=a,type='fetch',top=true)=>assert.equal(permitted(method,raw,t,type,top),null)
  for(const m of ['POST','PUT','DELETE','PATCH','OPTIONS','HEAD']) deny(m,origin+readLookup(a.app))
  for(const p of ['/api/ops/feedbacks','/api/identity','/api/feedback','/api/feedback/app?app=unknown',
        '/api/feedback/app?app=lessdo&app=orchard','/admin','/favicon.ico','/assets/js/alien.js']) deny('GET',origin+p)
  deny('GET',origin+readLookup('orchard'))
  deny('GET',origin+readLookup(a.app),other)
  deny('GET','https://other.invalid/')
  deny('GET','https://invalid@'+host+'/')
  deny('GET',origin+'/',a,'document',false)
  assert.equal(permitted('GET',origin+readLookup(a.app),a,'fetch',true),readLookup(a.app))
}
// The browser has no direct network capability. Only this function can reach
// production and only by exact HTTPS GET, without cookies, auth or redirects.
const agent = new https.Agent({keepAlive:true,maxSockets:4})
function remote(key){
  assert.ok(Object.hasOwn(sha,key) || [readLookup('lessdo'),readLookup('orchard')].includes(key))
  report.network.publicGET++
  if(key.startsWith('/api/')) report.network.lookups++
  return new Promise((resolve,reject)=>{
    const req = https.get({hostname:host,port:443,path:key,agent,rejectUnauthorized:true,
      headers:{'Accept-Encoding':'identity','Cache-Control':'no-cache','Accept':assetKind(key)+', */*;q=0.1'}}, res=>{
      if(res.statusCode !== 200) {
        res.resume()
        reject(new Error('HTTP '+res.statusCode+' for allowed resource '+key))
        return
      }
      const chunks=[]
      let length=0
      const max = key.startsWith('/api/') ? 2048 : 512*1024
      res.on('error',reject)
      res.on('data',chunk=>{
        length+=chunk.length
        if(length>max){res.destroy(new Error('Response too large'));return}
        chunks.push(chunk)
      })
      res.on('end',()=>resolve({body:Buffer.concat(chunks),headers:res.headers}))
    })
    req.on('error',reject)
    req.setTimeout(10000,()=>req.destroy(new Error('Read timeout')))
  })
}
function offline(key,test){
  const headers={'content-type':assetKind(key)+'; charset=utf-8'}
  if (Object.hasOwn(sha,key)){
    const relative = key==='/' ? 'index.html' : key.slice(1)
    const delta = path.join(__dirname,'live-web',relative)
    const original = path.join(__dirname,'legacy/web',relative)
    return {headers,body:fs.readFileSync(fs.existsSync(delta)?delta:original)}
  }
  assert.equal(key, readLookup(test.app))
  return {headers,body:Buffer.from(JSON.stringify({appCode:test.app,name:names[test.app]}))}
}
async function verified(key,test){
  const {body,headers} = live ? await remote(key) : offline(key,test)
  const type = (headers['content-type']||'').split(';')[0].trim().toLowerCase()
  if (key.endsWith('.js')) {
    if(!['application/javascript','text/javascript'].includes(type)) throw Error('Non-JavaScript response for '+key)
  } else if (type!==assetKind(key)) throw Error('Unexpected media type for '+key)
  if (Object.hasOwn(sha,key)){
    if(digest(body) !== sha[key]) throw Error('Deployed bytes differ from staging for '+key)
  } else {
    let item
    try {item=JSON.parse(body)} catch { throw Error('Invalid public app label JSON') }
    if(key!==readLookup(test.app) || item?.name!==names[test.app] || item?.appCode!==test.app ||
        Object.keys(item).sort().join(',')!=='appCode,name') throw Error('App code or name mismatch for '+test.app)
  }
  const safeHeaders={}
  for(const name of ['content-type','content-security-policy','x-content-type-options','cross-origin-opener-policy',
       'cross-origin-resource-policy','cross-origin-embedder-policy','referrer-policy','cache-control']) {
    if(typeof headers[name]==='string') safeHeaders[name]=headers[name]
  }
  return {status:200,headers:safeHeaders,body}
}
async function run(browser,test){
  const context = await browser.newContext({locale:'zh-CN',viewport:{width:390,height:844},
    serviceWorkers:'block',acceptDownloads:false,storageState:{cookies:[],origins:[]}})
  const records=[], errors=[]
  // WorkHappy emits a visit beacon on render and retries with a POST if the browser
  // refuses it. Short circuit before either API is reached. The GET-only gate remains.
  await context.addInitScript(() => {
    Object.defineProperty(navigator,'sendBeacon',{ configurable:false, value:()=>true })
    window.addEventListener('submit',event=>event.preventDefault(),true)
  })
  const page = await context.newPage()
  page.setDefaultTimeout(12000)
  page.on('pageerror',()=>errors.push('Uncaught browser exception'))
  await context.routeWebSocket('**/*', socket=>{report.blocked++;errors.push('WebSocket blocked');socket.close()})
  await context.route('**/*',async route=>{
    const req = route.request()
    let key = null
    try {key = permitted(req.method(),req.url(),test,req.resourceType(),req.frame()===page.mainFrame())} catch {}
    if(!key) {
      report.blocked++
      if(!live) console.error("Offline denied resource:",req.resourceType(),req.method(),new URL(req.url()).pathname.slice(0,60))
      if(req.method()!=='GET'){report.deniedWrites++; errors.push('Unexpected write method blocked')}
      if(req.url().startsWith(origin+'/api/')) errors.push('Unexpected API blocked')
      return route.abort('blockedbyclient')
    }
    try {
      // Cache only exact, hash-verified static assets across the 8 fresh contexts.
      // Re-read the document and app labels for each page.
      const cache = key.startsWith('/assets/')
      if (!cache || !seen.has(key)) seen.set(key,verified(key,test))
      const response=await seen.get(key)
      records.push(key)
      await route.fulfill(response)
    } catch (e) {
      errors.push(e.message)
      await route.abort('failed').catch(()=>{})
    }
  })
  try {
    await page.goto(origin+'/'+test.hash,{waitUntil:'load',timeout:25000})
    const title = test.app ? names[test.app]+' · '+(test.lang==='en'?'Feedback':'意见与建议') : test.title
    await page.locator(test.selector||'.feedback-page #message').first().waitFor({state:'visible'})
    await page.waitForFunction(expected => document.title===expected && !document.querySelector('#app-boot'),title)
    if (test.app) {
      const en=test.lang==='en'
      assert.equal(await page.locator('.nav-title').textContent(),title)
      assert.equal(await page.locator('.feedback-page').getAttribute('lang'),en?'en':'zh-CN')
      assert.equal((await page.locator('button.submit').textContent()).trim(),en?'Send feedback':'提交')
      assert.equal(await page.locator('button.submit').isEnabled(),true)
      assert.equal(await page.locator('#message').inputValue(),'')
      assert.equal(await page.locator('#contact').inputValue(),'')
    } else if(test.login) {
      assert.equal(await page.locator('input[type="password"]').count(),1)
      assert.equal(await page.evaluate(()=>document.documentElement.style.colorScheme),'dark')
    } else if(test.work){
      assert.equal(await page.locator('.wh .point-title').count(),3)
      assert.equal(await page.evaluate(()=>document.documentElement.style.getPropertyValue('--color-primary')),'#ffc857')
    } else {
      assert.equal(await page.locator('.feedback-page #message').count(),0)
    }
    assert.equal(page.url(),origin+'/'+test.hash)
    assert.equal(records.filter(k=>k==='/').length,1)
    assert.deepEqual(records.filter(k=>k.startsWith('/api/')),test.app?[readLookup(test.app)]:[])
    for(const key of test.app ? [expectedNew,newCSS] : [expectedOld,oldCSS]) assert.ok(records.includes(key),'Missing '+key)
    for(const key of test.app ? [expectedOld,oldCSS] : [expectedNew,newCSS]) assert.ok(!records.includes(key),'Unexpected '+key)
    assert.equal((await context.cookies()).length,0)
    if(errors.length) throw Error(errors[0])
    report.checks.push({hash:test.hash,entry:test.app?'new':'legacy',title,assets:records.filter(k=>k.startsWith('/assets/')).length,pass:true})
  } catch(e) {
    throw Error(test.hash+' — '+(errors[0]||e.message.split('\n')[0]))
  } finally { await context.close() }
}
async function main(){
  verifyFirewall()
  const browser=await chromium.launch({channel:'chrome',headless:true,args:[
    '--disable-background-networking','--disable-component-update','--disable-sync','--disable-extensions',
    '--disable-quic','--no-pings','--host-resolver-rules=MAP * ~NOTFOUND','--proxy-server=http://127.0.0.1:0'
  ]})
  report.browser=browser.version()
  try {
    for(const test of tests) await run(browser,test)
    assert.equal(report.checks.length,8)
    assert.equal(report.deniedWrites,0)
    assert.equal(report.network.lookups,live?4:0)
    report.indexSHA256=sha['/']
    report.result='PASS'
  } finally { await browser.close() }
}
main().catch(e=>{report.unexpected.push(e.message);process.exitCode=1}).finally(()=>{
  agent.destroy()
  console.log(JSON.stringify(report,null,2))
})
