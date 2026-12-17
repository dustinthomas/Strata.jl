const {chromium}=require('playwright');
const assert=require('node:assert/strict');
const url=require('node:url').pathToFileURL(process.cwd()+'/build/fields.html').href;
(async()=>{
    const browser=await chromium.launch({executablePath:process.env.CHROMIUM || '/usr/bin/chromium'});
    try {
        const p=await browser.newPage({viewport:{width:1100,height:850}});
        p.setDefaultTimeout(6000);
        const errors=[];
        p.on('pageerror',e=>{errors.push(e.message);console.error(e.message)});
        p.on('console',m=>console.log(m.text()));
        await p.goto(url);
        const renderer=name=>p.waitForFunction(n=>document.querySelector('#backend').textContent===n,name);
        await renderer('WebGL 2');
        await p.screenshot({path:'build/field-view.png'});
        for(const id of ['heat','orbit','heat']){
            await p.click('#'+id);
            await renderer('WebGL 2');
            // Draw and sample synchronously before the browser swaps buffers.
            const error=await p.evaluate(()=>{
                const get=id=>document.getElementById(id);
                const canvas=get('gpu'), copy=document.createElement('canvas');
                const w=copy.width=canvas.width, h=copy.height=canvas.height;
                const ctx=copy.getContext('2d');
                get('phase').value=37;
                get('phase').dispatchEvent(new Event('input'));
                ctx.drawImage(canvas,0,0);
                const a=ctx.getImageData(0,0,w,h).data;
                get('software').click();
                const b=get('cpu').getContext('2d').getImageData(0,0,w,h).data;
                get('software').click();
                let max=0;
                // The CPU canvas border uses a different stroke rasterizer.
                for(let y=2;y<h-2;y++)for(let x=2;x<w-2;x++)for(let k=0;k<3;k++){
                    const i=4*(y*w+x)+k;
                    max=Math.max(max,Math.abs(a[i]-b[i]));
                }
                return max;
            });
            assert(error<=3,'Channel mismatch '+error);
            await p.locator('#gpu').screenshot({path:'build/'+id+'-gl.png'});
            await p.check('#software');
            await renderer('CPU');
            await p.locator('#cpu').screenshot({path:'build/'+id+'-cpu.png'});
            await p.uncheck('#software');
        }
        await p.selectOption('#mode',{index:2});
        await p.click('#play');
        await p.waitForFunction(()=>document.querySelector('#phase').value>42);
        await p.click('#play');
        await p.evaluate(()=>{
            window.ext=document.querySelector('#gpu').getContext('webgl2').getExtension('WEBGL_lose_context');
            ext.loseContext();
        });
        await renderer('CPU');
        await p.click('#orbit');
        await p.evaluate(()=>ext.restoreContext());
        await renderer('WebGL 2');
        await p.click('#heat');
        assert.equal(await p.inputValue('#mode'),'5 × 4');
        const bad=await browser.newPage();
        await bad.addInitScript(()=>{
            const proto=WebGL2RenderingContext.prototype;
            const source=proto.shaderSource;
            proto.shaderSource=function(shader,code){
                return source.call(this,shader,code.includes('sampler2D field')?'invalid':code);
            };
        });
        await bad.goto(url);
        await bad.waitForFunction(()=>document.querySelector('#backend').textContent==='CPU',null,{timeout:6000});
        await bad.close();
        await p.addInitScript(()=>{
            const get=HTMLCanvasElement.prototype.getContext;
            HTMLCanvasElement.prototype.getContext=function(k,...args){return k==='webgl2'?null:get.call(this,k,...args)};
        });
        await p.setViewportSize({width:390,height:800});
        await p.reload();
        await renderer('CPU');
        await p.click('#orbit');
        assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
        assert.deepEqual(errors,[]);
        console.log('FIELD_BROWSER_OK');
    }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
