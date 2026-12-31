// Opens the published test web app in Safari's engine and prints what happens.
import { webkit, devices } from 'playwright';
for (const [n,o] of [['safari',{}],['safari-dark',{colorScheme:'dark'}],['iphone',devices['iPhone 15']]]) {
  const br=await webkit.launch(); const p=await (await br.newContext(o)).newPage(); const t=Date.now(); const at=()=>((Date.now()-t)/1000).toFixed(1);
  console.log('STATE|',n,br.version());
  p.on('console',m=>console.log('LOG|',n,at(),m.type(),m.text().slice(0,500)));
  p.on('pageerror',e=>console.log('PAGEERR|',n,at(),String(e.stack||e).slice(0,700)));
  p.on('requestfailed',r=>console.log('FAILED|',n,at(),r.url().slice(0,160),r.failure()?.errorText));
  p.on('response',r=>console.log('RES|',n,at(),r.status(),r.url().slice(0,140)));
  await p.goto('https://marznet-test.web.app/app',{waitUntil:'commit'}).catch(e=>console.log('PAGEERR|',n,e.message));
  for(let i=0;i<25;i++){ await p.waitForTimeout(2000); const s=await p.evaluate(()=>!!document.querySelector('flutter-view,flt-glass-pane')).catch(String); if(i%5==0||s===true) console.log('STATE|',n,at(),'drawn',s); if(s===true) break; }
  await p.waitForTimeout(3000); await br.close();
}
