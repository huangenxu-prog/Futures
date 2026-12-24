// Scoped test of item 6 against the exact shipped Vela globals and host CSS.
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const browsers=require(process.env.PLAYWRIGHT_CORE||'playwright');
const browserName=process.env.VELA_BROWSER||'webkit';
(async()=>{
  const browser=await browsers[browserName].launch({headless:true});
  try {
    const page=await browser.newPage({viewport:{width:390,height:844}});
    const html=fs.readFileSync('ChartAssets/Vela/index.html','utf8');
    await page.setContent('<html><head><style>'+html.match(/<style>([\s\S]*?)<\/style>/)[1]+'</style></head><body>'+html.match(/<body>([\s\S]*?)<script/)[1]+'</body></html>');
    await page.evaluate(()=>{window.nativeEvents=[];window.webkit={messageHandlers:{qihuiVela:{postMessage:m=>window.nativeEvents.push(m)}}}});
    for(const file of ['vela.global.min.js','vela-pinets.global.min.js','bridge.js'])await page.addScriptTag({path:path.resolve('ChartAssets/Vela',file)});
    const bars=Array.from({length:240},(_,i)=>{let close=3100+i*.5+Math.sin(i/5)*4;return {time:1700000000000+i*900000,open:close-.3,close,high:close+1,low:close-1,volume:100+i}});
    const studies=[
      {id:'ma1',title:'MA',source:'',nativeType:'moving-average',placement:'overlay'},
      {id:'ma2',title:'MA',source:'',nativeType:'moving-average',placement:'overlay'},
      {id:'macd',title:'MACD',source:'',nativeType:'macd',placement:'pane'}
    ];
    assert.equal(await page.evaluate(({bars,studies})=>window.qihuiUpdate({symbol:'DCE.v2705',timeframe:'15',bars,studies,tick:1,dark:true,up:'#ff4d4f',down:'#00caca',background:'#000000',compactDetail:true,detailGesturePaging:true,immersiveNavigation:true,drawingToolbar:false,initialVisibleBars:80,viewportProbe:true}),{bars,studies}),true);
    // Real rows and numeric readouts must exist before checking suppression.
    await page.waitForFunction(()=>document.querySelectorAll('[data-vela-pane]>div').length>=3&&[...document.querySelectorAll('[data-vela-pane]>div')].every(e=>e.children[3]?.textContent?.trim()),undefined,{timeout:15000});
    const inspect=()=>page.evaluate(()=>({
      rows:[...document.querySelectorAll('[data-vela-pane]>div')].map(e=>({title:e.children[0]?.textContent,value:e.children[3]?.textContent,rect:e.getBoundingClientRect().toJSON(),pointer:getComputedStyle(e).pointerEvents,shadow:e.style.boxShadow})),
      fold:[...document.querySelectorAll('.vela-ind-fold')].map(e=>getComputedStyle(e).display),
      controls:[...document.querySelectorAll('[data-vela-pane] button.vela-ind-ctl,[data-vela-pane] button.vela-ind-close')].map(e=>getComputedStyle(e).display),
      count:chart.indicators().length,range:chart.getVisibleRange(),errors:nativeEvents.filter(m=>m.type==='error')
    }));
    const verify=state=>{
      assert(state.fold.length>0&&state.fold.every(x=>x==='none'),'fold must exist and be hidden');
      assert(state.controls.length>=4&&state.controls.every(x=>x==='none'),'native controls must exist and be hidden');
      assert(state.rows.every(r=>r.pointer==='none'&&r.title&&/\d/.test(r.value||'')),JSON.stringify(state.rows));
      assert.equal(state.count,3);assert.deepEqual(state.errors,[]);
    };
    const before=await inspect();verify(before);
    for(const r of before.rows){
      const x=r.rect.x+Math.min(12,r.rect.width/2),y=r.rect.y+r.rect.height/2;
      assert(await page.evaluate(({x,y})=>!document.elementFromPoint(x,y)?.closest('[data-vela-pane]'),{x,y}),'read-only legend intercepted touch');
      await page.mouse.click(x,y);
    }
    const after=await inspect();verify(after);
    assert.deepEqual(after.rows.map(r=>r.title),before.rows.map(r=>r.title));
    // Plot drag on the native input canvas, using a real pointer stream.
    await page.mouse.move(140,260);await page.mouse.down();await page.mouse.move(270,260,{steps:12});await page.mouse.up();
    await page.waitForTimeout(400);
    assert.notDeepEqual((await inspect()).range,before.range,'native plot pan must still change visible range');
    verify(await inspect());
    console.log('DETAIL_READONLY_LEGEND_ACTUAL_VELA_OK',browserName);
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exit(1)});
