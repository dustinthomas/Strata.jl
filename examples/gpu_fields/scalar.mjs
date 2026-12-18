// One fixed-size prepass, followed by the validated Strata image and border.
const el = id => document.getElementById(id);
const gpu = el('gpu'), cpu = el('cpu'), gl = gpu.getContext('webgl2', {antialias:false, alpha:false});
const w = gpu.width, h = gpu.height, values = new Float32Array(w*h);
const missing = [255,0,180,255], pixels = new ImageData(w,h);
let generation = 0, uploads = 0, palettes = 0, layer = null, broken = false;
function step() {
    const amplitude = 10 * Math.cos(generation * Math.PI / 30);
    for (let j=0; j<h; j++) for (let i=0; i<w; i++) {
        values[j*w+i] = i>=379 && i<392 && j>=83 && j<96 ? NaN :
            amplitude * Math.sin(3*Math.PI*(i+.5)/w) * Math.sin(2*Math.PI*(j+.5)/h);
    }
    generation++;
}
function prepareScalar() {
    if (gl.getParameter(gl.MAX_TEXTURE_SIZE)<1025) throw Error('Texture limit');
    const session = createSession(gl, {...shaders, validated:true,
        textures:[{slot:1,w,h,argb:new Uint8Array(w*h*4)}]});
    drawSession(session, commands.scalar, {readback:false});
    const prog = link(gl, shaders.quad, shaders.scalar);
    const fbo = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER,fbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_2D,session.images[1],0);
    if (gl.checkFramebufferStatus(gl.FRAMEBUFFER)!==gl.FRAMEBUFFER_COMPLETE) throw Error('Field target');
    const loc = name => gl.getUniformLocation(prog,name);
    return {prog, session, fbo, samples:tex2d(gl,gl.NEAREST), table:tex2d(gl,gl.NEAREST),
        colors:loc('colors'), bounds:loc('bounds'), missing:loc('missingColor'), seq:0, palette:-1};
}
function accelerate(index, low, high) {
    const a = layer ??= prepareScalar();
    gl.bindFramebuffer(gl.FRAMEBUFFER,a.fbo);
    gl.viewport(0,0,w,h);
    gl.disable(gl.SCISSOR_TEST);
    gl.disable(gl.BLEND);
    gl.useProgram(a.prog);
    gl.bindVertexArray(null);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D,a.samples);
    if (generation!==a.seq) {
        gl.texImage2D(gl.TEXTURE_2D,0,gl.R32F,w,h,0,gl.RED,gl.FLOAT,values);
        uploads++;
        a.seq=generation;
    }
    gl.activeTexture(gl.TEXTURE1);
    gl.bindTexture(gl.TEXTURE_2D,a.table);
    if (index!==a.palette) {
        gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA8,1025,1,0,gl.RGBA,gl.UNSIGNED_BYTE,tables[index]);
        palettes++;
        a.palette=index;
    }
    gl.uniform1i(a.colors,1);
    gl.uniform2f(a.bounds,low,high);
    gl.uniform4f(a.missing,1,0,180/255,1);
    gl.drawArrays(gl.TRIANGLES,0,3);
    gl.bindFramebuffer(gl.FRAMEBUFFER,null);
    drawSession(a.session,commands.scalar,{present:true,readback:false});
    if (gl.getError()!==gl.NO_ERROR) throw Error('Scalar pass failed');
}
function paintCPU(index, low, high) {
    const table=tables[index], ctx=cpu.getContext('2d');
    for (let y=0; y<h; y++) for (let x=0; x<w; x++) {
        const v=values[(h-1-y)*w+x], start=(y*w+x)*4;
        if (!Number.isFinite(v)) { pixels.data.set(missing,start); continue; }
        const t=v<low ? 0 : v>high ? 1 : high===low ? .5 : (v-low)/(high-low);
        const k=t*1024, n=Math.floor(k);
        const offset=4*(k-n===.5 && n%2===0 ? n : Math.round(k));
        for (let c=0; c<4; c++) pixels.data[start+c]=table[offset+c];
    }
    ctx.putImageData(pixels,0,0);
    ctx.strokeStyle='#76a9c2';
    ctx.strokeRect(.5,.5,w-1,h-1);
}
function renderScalar() {
    const index=el('palette').selectedIndex;
    const low=Math.fround(el('low').valueAsNumber), high=Math.fround(el('high').valueAsNumber);
    if (!Number.isFinite(low) || !Number.isFinite(high) || low>high) {
        el('metrics').textContent='Enter finite bounds with Min ≤ Max.';
        return;
    }
    let useGPU=gl && !broken && !gl.isContextLost() && !el('manual').checked;
    if (useGPU) {
        try { accelerate(index,low,high); }
        catch (e) { broken=true; useGPU=false; console.warn(e); }
    }
    if (!useGPU) paintCPU(index,low,high);
    cpu.hidden=!!useGPU;
    gpu.hidden=!useGPU;
    const legend=el('legend').getContext('2d');
    const colors=new Uint8ClampedArray(tables[index]);
    if (low===high) for (let i=0; i<1025; i++) colors.copyWithin(i*4,2048,2052);
    legend.putImageData(new ImageData(colors,1025,1),0,0);
    el('backend').textContent=useGPU ? 'WebGL 2' : 'CPU';
    el('lower').textContent=low+' mm';
    el('upper').textContent=high+' mm';
    el('metrics').textContent='Step '+(generation-1)+' · Grid uploads '+uploads+' · Palette uploads '+palettes;
}
gpu.addEventListener('webglcontextlost', e=>{e.preventDefault(); layer=null; renderScalar();});
gpu.addEventListener('webglcontextrestored', ()=>{broken=false; renderScalar();});
for (const id of ['manual','palette','low','high']) el(id).onchange=renderScalar;
el('step').onclick=()=>{step(); renderScalar();};
step();
renderScalar();
