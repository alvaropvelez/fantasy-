// Ejecutar con Playwright y Chromium instalados en el entorno de pruebas.
import {chromium} from 'playwright';
import assert from 'node:assert/strict';
const b=await chromium.launch();
try {
 const p=await b.newPage({viewport:{width:390,height:844},hasTouch:true, isMobile:true});
 p.setDefaultTimeout(5800);
 const errors=[];
 p.on('pageerror',e=>errors.push(String(e)));
 p.on('console',m=>{if(m.type()==='error')errors.push(m.text())});
 await p.goto(new URL('../web/index.html',import.meta.url).href);
 const loc=sel=>p.locator(sel),tap=sel=>loc(sel).first().tap();
 const act=k=>tap('[data-action="'+k+'"]:visible');
 const confirm=()=>act('confirm'),close=()=>act('dismiss'),nav=k=>tap('nav [data-go="'+k+'"]');
 assert.equal(await loc('.match').count(),10);
 await act('wrap');
 for(let i=0;i<10;i++){
  await loc('#wrapSelect').selectOption(String(i));
  assert.equal(await p.evaluate(()=>document.querySelector('dialog').scrollWidth<=document.querySelector('dialog').clientWidth),true);
 }
 const [download]=await Promise.all([p.waitForEvent('download'),act('wrapCard')]);
 assert.match(download.suggestedFilename(),/^Once-Wrap-.*\.png$/);
 assert.equal(await download.failure(),null);
 await close();
 await act('knockout');
 assert.match(await loc('#content').innerText(),/CAMPEÓN/);
 assert.equal(await loc('.cupMatch').count(),7);
 await close();
 await nav('team');
 for(const form of ['640','631','622']){
  await loc('#formation').selectOption(form);
  await confirm();await act('suggest');await confirm();
  assert.equal(await loc('#formation').inputValue(),form);
  assert.equal(await loc('#pitch [data-player]').count(),11);
  await act('save');await p.reload();await nav('team');
  assert.equal(await loc('#formation').inputValue(),form);
  assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
 }
 await nav('home');
 for (const kind of ['best','worst','up','down']){
  await tap('[data-kind="'+kind+'"]');
  assert.equal(await loc('dialog [data-player]').count(),11);
  await close();
 }
 await act('clubs');assert.equal(await loc('.clubGrid button').count(),20);
 await loc('#clubDivision').selectOption('2');
 assert.equal(await loc('.clubGrid button').count(),22);
 await act('club');await tap('dialog [data-player]');
 await tap('dialog [data-range=three]');
 assert.equal(await loc('#chart circle').count(),3);

 await close();
 await nav('team');
 await tap('#pitch [data-player]');await act('boost');await confirm();
 assert.match(await loc('#metrics').innerText(),/149,0/);
 await nav('market');await act('rivals');
 await tap('dialog summary');await tap('dialog details[open] [data-player]');
 await act('clause');await confirm();
 await act('transfers');assert.match(await loc('dialog').innerText(),/Clausulazo/);await close();
 await nav('home');await act('createLeague');
 await loc('#leagueName').fill('Liga cántabra');await loc('#division').selectOption('2');
 await Promise.all([p.waitForEvent('load'),confirm()]);
 assert.equal(await loc('.match').count(),11);
 await act('clubs');assert.equal(await loc('.clubGrid button').count(),22);
 await loc('#clubDivision').selectOption('1');await act('club');await act('guest');
 assert.equal(await loc('dialog [data-buy]').count(),0);
 await tap('dialog [data-range=three]');assert.equal(await loc('#chart circle').count(),3);await close();
 await act('reward');
 assert.match(await loc('#metrics').innerText(),/150,5/);
 await nav('team');await act('coach');assert.equal(await loc('#pickCoach option').count(),23);
 await loc('#pickCoach').selectOption({index:1});await confirm();
 await act('save');await p.reload();
 await nav('team');
 assert.match(await loc('#squadInfo').innerText(),/Técnico/);
 await nav('market');assert.equal(await loc('#mlist .player').count(),15);
 await tap('#mlist [data-buy]');await confirm();
 await nav('team');await act('save');await nav('home');await act('transfers');
 assert.match(await loc('dialog').innerText(),/Compra/);await close();
 await act('cookies');await tap('[data-allow=no]');await close();
 await act('leagues');await Promise.all([p.waitForEvent('load'),act('switchLeague')]);
 assert.equal(await loc('.match').count(),10);
 assert.deepEqual(errors,[]);
 console.log('Recorrido móvil correcto');
} finally { await b.close(); }
