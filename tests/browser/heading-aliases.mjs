import assert from 'node:assert/strict';
import {mkdtempSync,writeFileSync,readFileSync,statSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,extname} from 'node:path';
import {spawnSync} from 'node:child_process';
import {createServer} from 'node:http';
import {fileURLToPath} from 'node:url';
import {chromium} from 'playwright';

// A GitHub-style fragment (#vuejs for "Vue.js", whose ID is vue-js) must scroll
// to its heading in the reader, not merely satisfy check.
const repo=fileURLToPath(new URL('../../',import.meta.url));
const root=mkdtempSync(join(tmpdir(),'lattice-heading-aliases-'));const site=join(root,'wiki');
const run=(file,args,cwd=repo)=>{const r=spawnSync(process.execPath,[join(repo,file),...args],{cwd,encoding:'utf8',timeout:60000});assert.equal(r.status,0,r.stdout+r.stderr);return r;};
run('scripts/create-wiki.mjs',[site]);
const collections=join(site,'collections.cfg');writeFileSync(collections,readFileSync(collections,'utf8').replace('[Guides]','[guides]'));
const filler=n=>Array.from({length:n},(_,i)=>`Paragraph ${i} keeps the next section below the fold so a fragment has to scroll.`).join('\n\n');
const put=(name,body)=>writeFileSync(join(site,`content/guides/${name}.md`),`---\ntitle: ${name}\ndescription: Alias fixture\n---\n${body}\n`);
put('shiny',`## Contents\n\n- [Vue.js](#vuejs)\n- [Feedback / Alert / Notification](#feedback--alert--notification)\n\n${filler(40)}\n\n### Feedback / Alert / Notification\n\n${filler(5)}\n\n### Vue.js\n\nVue section.\n\n${filler(40)}\n\n### Lattice-Sea.rch\n\nIts GitHub fragment is the reader's search ID, so it gets no alias.\n`);
put('linker','Read about [Vue in Shiny](shiny.md#vuejs).');
const cli='_build/js/debug/build/kurisu/lattice/cmd/main/main.js';
assert.equal(JSON.parse(run(cli,['check','--format','json'],site).stdout).violations.length,0);
run(cli,['build'],site);
const output=join(site,'dist');const html=readFileSync(join(output,'guides/shiny/index.html'),'utf8');
assert.ok(html.includes('<h3 id="vue-js"><span id="vuejs"></span>Vue.js</h3>'));
assert.ok(html.includes('<h3 id="lattice-sea-rch">Lattice-Sea.rch</h3>'));
assert.equal(html.split('id="lattice-search"').length,2);
const server=createServer((req,res)=>{try{let path=join(output,decodeURIComponent(new URL(req.url,'http://local').pathname));if(statSync(path).isDirectory())path=join(path,'index.html');res.setHeader('Content-Type',({'.html':'text/html','.js':'text/javascript','.css':'text/css','.json':'application/json','.wasm':'application/wasm'})[extname(path)]??'application/octet-stream');res.end(readFileSync(path));}catch{res.writeHead(404);res.end();}});
await new Promise(r=>server.listen(0,'127.0.0.1',r));const base=`http://127.0.0.1:${server.address().port}`;
const browser=await chromium.launch({chromiumSandbox:true,...(process.env.LATTICE_BROWSER_CHANNEL?{channel:process.env.LATTICE_BROWSER_CHANNEL}:{})});
try{
 for(const width of [1280,375]){
  const page=await browser.newPage({viewport:{width,height:800},reducedMotion:'reduce'});
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  const ready=()=>page.waitForFunction(()=>!document.querySelector('main[aria-busy="true"]')&&document.querySelector('#lattice-controls')&&!document.querySelector('#lattice-controls').disabled);
  // The heading itself is on screen, below the sticky masthead, after a real scroll.
  // Polled, since scrolling and layout can settle after navigation resolves.
  const measure=heading=>{const h=[...document.querySelectorAll('article h3')].find(e=>e.textContent.trim().startsWith(heading))?.getBoundingClientRect();const m=document.querySelector('.masthead');return{scrolled:scrollY>0,top:h?.top,bottom:h?.bottom,masthead:m&&getComputedStyle(m).display!=='none'?m.getBoundingClientRect().bottom:0,height:innerHeight};};
  const landed=async(text,label)=>{
   const settled=`(()=>{const b=(${measure})(${JSON.stringify(text)});return b.scrolled&&b.top!==undefined&&b.top>=b.masthead&&b.bottom<=b.height/2;})()`;
   try{await page.waitForFunction(settled,undefined,{timeout:5000});}
   catch{assert.fail(`${label} at ${width}px: ${JSON.stringify(await page.evaluate(measure,text))}`);}
  };
  // Direct load.
  await page.goto(base+'/guides/shiny/#vuejs');await ready();
  await landed('Vue.js','direct load');
  assert.equal(await page.evaluate(()=>document.querySelector(':target')?.id),'vuejs');
  // The permalink and table of contents keep the canonical ID.
  const permalink=page.locator('article h3#vue-js .section-permalink');
  assert.equal(await permalink.count(),1);assert.equal(await permalink.getAttribute('href'),'#vue-js');
  // Same-page link.
  await page.evaluate(()=>{history.replaceState(null,'',location.pathname);scrollTo(0,0);});
  await page.locator('article').getByRole('link',{name:'Feedback / Alert / Notification',exact:true}).click();
  await landed('Feedback / Alert / Notification','same-page click');
  assert.equal(new URL(page.url()).hash,'#feedback--alert--notification');
  // Cross-page link through the reader's client-side navigation.
  await page.goto(base+'/guides/linker/');await ready();
  await page.locator('article').getByRole('link',{name:'Vue in Shiny',exact:true}).click();
  await page.waitForURL(url=>url.pathname==='/guides/shiny/'&&url.hash==='#vuejs');await ready();
  await landed('Vue.js','cross-page click');
  // Every ID on the page is unique, including the search control the colliding heading spared.
  assert.equal(await page.evaluate(()=>{const ids=[...document.querySelectorAll('[id]')].map(e=>e.id);return ids.length-new Set(ids).size;}),0);
  assert.deepEqual(errors,[]);
  await page.close();
 }
}finally{await browser.close();server.close();}
console.log('Heading aliases: GitHub-style fragments scroll to their headings on direct load, same-page and cross-page navigation at 1280px and 375px; canonical IDs and unique IDs kept');
