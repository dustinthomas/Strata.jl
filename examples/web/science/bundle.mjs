import {readFileSync, writeFileSync, mkdirSync} from 'node:fs';
import {gzipSync} from 'node:zlib';

const name = process.argv[2];
if (!['pelagic','flux'].includes(name)) throw Error('Choose pelagic or flux');
const title = name === 'flux' ? 'Flux • Battery thermal lab' : 'Pelagic • Sonar survey';
const source = new URL('./', import.meta.url);
const build = new URL('../../../build/web/'+name+'/', source);
const docs = new URL('../../../docs/src/assets/demos/'+name+'/', source);
const read = (dir, name) => readFileSync(new URL(name, dir));
const files = {
  'app.wasm': read(build, 'app.wasm'),
  'atlas.bin.gz': gzipSync(read(build, 'atlas.bin'), {level:9})
};
const shaders = Object.fromEntries(['vert','frag','kawaseVert','kawaseFrag'].map(
  name => [name, read(build, name + '.glsl').toString()]
));
const executor = read(source, '../element_viewer/host/gl_exec.mjs').toString();
const dpr = read(source, '../element_viewer/host/dpr.mjs').toString();
const host = read(source, 'host.js').toString();
const template = read(source, 'index.html').toString().replaceAll('PROJECT_TITLE', title);
// Retain the font and Strata notices in both distributable pages.
const notices = ['NOTICE', 'LICENSE', 'assets/fonts/LICENSE'].map(
  name => read(source, '../../../' + name).toString()
).join('\n');
const page = embedded => template.replace('/* BUNDLE */', () =>
  ['/*\n' + notices.replace(/\s+$/gm, "") + '\n*/', executor, dpr, 'const shaders = ' + JSON.stringify(shaders) + ';',
   'const embedded = ' + JSON.stringify(embedded) + ';', host].join('\n'));
mkdirSync(docs, {recursive:true});
for (const [name, bytes] of Object.entries(files)) writeFileSync(new URL(name, docs), bytes);
writeFileSync(new URL('index.html', docs), page(null));
const offline = Object.fromEntries(Object.entries(files).map(([name, bytes]) => [name, bytes.toString('base64')]));
writeFileSync(new URL(name+'.html', build), page(offline));
