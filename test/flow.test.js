// Walks drop, sort, credit, notes and rolodex with made-up clips and an in-memory database.
const {chromium}=require('playwright'),assert=require('assert'),path=require('path');
const seed=[['concepts/train',{name:'Train',parent:null,order:1}],['concepts/scripture',{name:'Scripture',parent:null,order:2}],['concepts/funny',{name:'Funny',parent:null,order:3,personal:true}]];
(async()=>{
  const b=await chromium.launch(),p=await b.newPage({viewport:{width:390,height:800}}),errors=[];p.on('pageerror',e=>errors.push(e.message));
  try{
    await p.addInitScript(seed=>{const M=new Map(seed),L=[];window.M=M;const fire=()=>L.forEach(([k,f])=>f({docs:[...M].filter(([q])=>q.split('/')[0]===k).map(([q,d])=>({id:q.slice(k.length+1),data:()=>d})),metadata:{fromCache:false}}));
      window.claude={use:async()=>({collection:k=>({onSnapshot:f=>{L.push([k,f]);setTimeout(fire,5)}}),doc:q=>({set:async d=>{await 0;M.set(q,JSON.parse(JSON.stringify(d)));fire()},delete:async()=>{M.delete(q);fire()}})})}},seed);
    await p.goto('file://'+path.join(__dirname,'..','index.html'),{waitUntil:'domcontentloaded'});
    const piles=async()=>(await p.locator('[data-pile]').allTextContents()).slice(0,3).map(t=>+t.match(/\d+$/)[0]),saved=()=>p.evaluate(()=>[...M].filter(([k])=>k.startsWith('clips/')).map(x=>x[1]));
    await p.click('nav [data-tab=drop]');
    await p.fill('#drop','https://youtu.be/AAAAAAAAAA1?si=x https://youtube.com/shorts/AAAAAAAAAA1 https://www.instagram.com/reel/BBBBBB1/?igsh=zz https://www.facebook.com/share/r/CCCC1/https://youtube.com/shorts/DDDDDDDDDD1');
    await p.click('#add');assert.match(await p.textContent('#said'),/Added 4 clips\. 1 already/);
    await p.click('nav [data-tab=sort]');assert.deepEqual(await piles(),[4,0,0]);
    await p.locator('[data-tick]').nth(0).check();await p.locator('[data-tick]').nth(1).check();await p.click('[data-arm=scripture]');await p.click('#label');await p.waitForTimeout(200);assert.deepEqual(await piles(),[2,2,0]);
    await p.locator('[data-tick]').nth(0).check();await p.click('[data-arm=funny]');await p.click('#label');await p.waitForTimeout(200);assert.deepEqual(await piles(),[1,2,0],'Just for me clips skip credit');
    await p.click('nav [data-tab=watch]');await p.fill('#by','Pastor <X>');await p.fill('#take','Rest');await p.fill('#notes','Line one\nLine two');await p.click('h1');await p.waitForTimeout(200);
    assert.ok((await saved()).some(c=>c.notes==='Line one\nLine two'),'notes save on leaving the box');
    await p.click('#keep');await p.waitForTimeout(200);await p.click('nav [data-tab=rolodex]');assert.match(await p.locator('.card').innerText(),/Pastor <X>[\s\S]*Line two/);
    assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth),390);assert.deepEqual(errors,[]);console.log('All checks passed');
  }finally{await b.close()}
})().catch(e=>{console.error(e);process.exit(1)});
