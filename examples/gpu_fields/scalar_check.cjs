const {chromium} = require('playwright');
const assert = require('node:assert/strict');
const url = require('node:url').pathToFileURL(process.cwd()+'/build/scalar.html').href;

(async()=>{
    const browser = await chromium.launch({executablePath:process.env.CHROMIUM || '/usr/bin/chromium'});
    try {
        const page = await browser.newPage();
        const errors = [];
        page.setDefaultTimeout(6000);
        page.on('pageerror', e=>{errors.push(e.message);console.error(e.message)});
        page.on('console', m=>console.log(m.text()));
        const backend = name=>page.waitForFunction(n=>document.querySelector('#backend').textContent===n,name);
        await page.goto(url);
        await backend('WebGL 2');
        await page.screenshot({path:'build/scalar-web.png'});
        const delta = await page.evaluate(()=>{
            const get = id=>document.getElementById(id);
            const canvas=get('gpu'), copy=document.createElement('canvas');
            const w=copy.width=canvas.width, h=copy.height=canvas.height;
            const ctx=copy.getContext('2d',{willReadFrequently:true});
            let max=0;
            for(let i=0;i<4;i++) for(const [lo,hi] of [[-10,10],[0,2],[0,0],[-3.4e38,3.4e38]]){
                get('low').value=lo;
                get('high').value=hi;
                get('palette').selectedIndex=i;
                get('palette').dispatchEvent(new Event('change'));
                if (canvas.hidden) throw Error('Unexpected fallback');
                ctx.drawImage(canvas,0,0);
                const a=ctx.getImageData(0,0,w,h).data;
                get('manual').click();
                const b=get('cpu').getContext('2d').getImageData(0,0,w,h).data;
                get('manual').click();
                for(let y=2;y<h-2;y++)for(let x=2;x<w-2;x++)for(let k=0;k<3;k++){
                    const off=4*(y*w+x)+k;
                    max=Math.max(max,Math.abs(a[off]-b[off]));
                }
            }
            return max;
        });
        assert(delta<=1,'Channel difference '+delta);
        const metrics=()=>page.textContent('#metrics');
        assert.match(await metrics(), /Grid uploads 1 · Palette uploads 4$/);
        await page.click('#step');
        assert.match(await metrics(), /Grid uploads 2 · Palette uploads 4$/);
        await page.evaluate(()=>{
            window.ext=document.getElementById('gpu').getContext('webgl2').getExtension('WEBGL_lose_context');
            ext.loseContext();
        });
        await backend('CPU');
        await page.click('#step');
        await page.evaluate(()=>window.ext.restoreContext());
        await backend('WebGL 2');
        assert.match(await metrics(), /Step 2 · Grid uploads 3 · Palette uploads 5$/);
        await page.addInitScript(()=>{
            const original=HTMLCanvasElement.prototype.getContext;
            HTMLCanvasElement.prototype.getContext=function(kind,...args){
                return kind==='webgl2' ? null : original.call(this,kind,...args);
            };
        });
        await page.setViewportSize({width:390,height:800});
        await page.reload();
        await backend('CPU');
        await page.click('#step');
        assert.match(await metrics(), /Step 1 · Grid uploads 0/);
        assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
        assert.deepEqual(errors,[]);
        console.log('Scalar field checks passed. Largest channel difference',delta);
    } finally { await browser.close(); }
})().catch(e=>{console.error(e);process.exitCode=1});
