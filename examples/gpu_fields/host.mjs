// Bundled with the Strata WebGL host by publish.jl.
const el = id => document.getElementById(id);
const canvas = el('gpu'), fallback = el('cpu'), ctx = fallback.getContext('2d');
const gl = canvas.getContext('webgl2', {antialias:false, alpha:false});
const n = 512, grid = new Float32Array(n*n);
let kind = 'heat', playing = false, last = 0, angle = 0, layers = {}, broken = false;
let pixels = ctx.createImageData(n,n);

function sample() {
    const [nx,ny] = el('mode').value.split(' × ').map(Number);
    for (let y=0; y<n; y++) {
        const sy = Math.sin(Math.PI*ny*(y+.5)/n);
        for (let x=0; x<n; x++) grid[y*n+x] = sy*Math.sin(Math.PI*nx*(x+.5)/n);
    }
    if (layers.heat) layers.heat.dirty = true;
}

function prepare(name, h) {
    const assets = {...shaders, validated:true,
        textures:[{slot:1,w:n,h,argb:new Uint8Array(n*h*4)}]};
    const session = createSession(gl, assets);
    const prog = link(gl, shaders.quad, shaders[name]);
    drawSession(session, commands[name], {readback:false});
    const fbo = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, session.images[1], 0);
    if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) throw Error('Target unavailable');
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    return {session, prog, fbo, tick:gl.getUniformLocation(prog,'tick'), dirty:true,
        input:name==='heat' ? tex2d(gl,gl.NEAREST) : null};
}

function hardware(h,t) {
    const a = layers[kind] ??= prepare(kind,h);
    gl.bindFramebuffer(gl.FRAMEBUFFER,a.fbo);
    gl.viewport(0,0,n,h);
    gl.disable(gl.SCISSOR_TEST);
    gl.useProgram(a.prog);
    gl.bindVertexArray(null);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D,a.input);
    if (a.input && a.dirty) {
        gl.texImage2D(gl.TEXTURE_2D,0,gl.R32F,n,n,0,gl.RED,gl.FLOAT,grid);
        a.dirty = false;
    }
    gl.uniform1f(a.tick,t);
    gl.drawArrays(gl.TRIANGLES,0,3);
    gl.bindFramebuffer(gl.FRAMEBUFFER,null);
    drawSession(a.session,commands[kind],{present:true,readback:false});
}

function software(h,t) {
    const data = pixels.data;
    for (let i=0; i<n*h; i++) {
        if (kind==='heat') {
            const z = grid[i]*t, f = Math.abs(z);
            data[4*i] = 255*(.08+f*((z<0?.1:1)-.08));
            data[4*i+1] = 255*(.115+f*((z<0?.82:.58)-.115));
            data[4*i+2] = 255*(.19+f*((z<0?1:.17)-.19));
        } else {
            const x = (i%n+.5)/n, y = ((i/n|0)+.5)/h;
            const u = (x-.32)*5, v = (y-.5)*2.5, d = u*u+v*v;
            const r = Math.max(0,1-Math.abs(y-(.6-.32*x))*60);
            const b = d<1 ? .2+.72*Math.max(0,u*Math.sin(t)-v*.4+Math.sqrt(1-d)*Math.cos(t)) : .02+.8*r;
            data[4*i] = 102*b;
            data[4*i+1] = 178.5*b;
            data[4*i+2] = 255*b;
        }
        data[4*i+3] = 255;
    }
    ctx.putImageData(pixels,0,0);
    ctx.strokeStyle = '#76a9c2';
    ctx.strokeRect(.5,.5,n-1,h-1);
}

function show() {
    const h = kind==='heat' ? n : n/2;
    const radians = angle*Math.PI/180;
    const t = kind==='heat' ? Math.cos(radians) : radians;
    if (canvas.height!==h) {
        canvas.height = fallback.height = h;
        pixels = ctx.createImageData(n,h);
    }
    let gpu = gl && !gl.isContextLost() && !broken && !el('software').checked;
    if (gpu) {
        try { hardware(h,t); }
        catch (e) { console.warn(e); broken = true; gpu = false; }
    }
    if (!gpu) software(h,t);
    canvas.hidden = !gpu;
    fallback.hidden = !!gpu;
    el('backend').textContent = gpu ? 'WebGL 2' : 'CPU';
    el('value').textContent = Math.round(angle)+'°';
    el('phase').value = angle;
}

function step(now) {
    if (!playing) return;
    if (last) angle = (angle + Math.min(100,now-last)*.075)%360;
    last = now;
    show();
    request = requestAnimationFrame(step);
}
let request;
el('play').onclick = () => {
    playing = !playing;
    last = 0;
    el('play').textContent = playing ? 'Pause' : 'Play';
    if (playing) request = requestAnimationFrame(step);
    else cancelAnimationFrame(request);
};
for (const name of ['heat','orbit']) el(name).onclick = () => {
    kind = name;
    for (const k of ['heat','orbit']) el(k).setAttribute('aria-pressed',String(k===kind));
    el('space').hidden = kind==='heat';
    el('science').hidden = kind!=='heat';
    show();
};
el('mode').onchange = () => {sample(); show();};
el('phase').oninput = () => {angle = Number(el('phase').value); show();};
el('software').onchange = show;
canvas.addEventListener('webglcontextlost',e => {e.preventDefault(); layers = {}; show();});
canvas.addEventListener('webglcontextrestored',() => {broken = false; show();});
sample();
show();
