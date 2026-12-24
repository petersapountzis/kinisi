// Local-only development proxy and rebuild watcher. Requires Node 20+ and Go.
import { spawn } from 'node:child_process';
import { watch, mkdtempSync, rmSync } from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';

const root = process.cwd();
const temp = mkdtempSync(path.join(os.tmpdir(), 'kinisi-dev-'));
const port = Number(process.env.KINISI_DEV_PORT || 8080);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('KINISI_DEV_PORT must be a valid port');
let backend, build, backendPort, revision = 0, busy = false, queued = false, timer, stopping = false;
const watchers = [];
const intentionalStops = new WeakSet();

const client = `<script>
(()=>{let seen=null,dirty=false,pending=false;
 const mark=()=>{dirty=true};document.addEventListener('input',mark,true);document.addEventListener('change',mark,true);
 function prompt(){const target=document.querySelector('dialog[open]')||document.body;const existing=document.getElementById('kinisi-dev-reload');if(existing){if(existing.parentElement!==target)target.append(existing);return}const bar=document.createElement('div');bar.id='kinisi-dev-reload';bar.setAttribute('role','status');bar.style.cssText='position:fixed;z-index:99999;top:8px;left:50%;transform:translateX(-50%);background:#243a60;color:white;padding:12px;border-radius:12px;font:14px system-ui;box-shadow:0 4px 18px #0004';bar.append('Update ready. Your edits may be unsaved. ');const button=document.createElement('button');button.textContent='Reload';button.style.cssText='margin-left:8px;padding:6px 10px';button.onclick=()=>{if(confirm('Reload and discard unsaved edits?'))location.reload()};bar.append(button);target.append(bar)}
 async function check(){try{const r=await fetch('/__kinisi_dev_version',{cache:'no-store'});if(!r.ok)return;const v=await r.text();if(seen===null)seen=v;else if(v!==seen){pending=true;seen=v}if(pending){if(dirty||document.querySelector('dialog[open]'))prompt();else location.reload()}}catch{}}
 setInterval(check,1000);check();
})();</script>`;

function reservePort() {
 return new Promise((resolve,reject)=>{const socket=net.createServer();socket.once('error',reject);socket.listen(0,'127.0.0.1',()=>{const p=socket.address().port;socket.close(()=>resolve(p));});});
}
function stopBackend() {
 return new Promise(resolve=>{
  if(!backend || backend.exitCode!==null){backend=null;resolve();return;}
  const child=backend;intentionalStops.add(child);child.once('exit',()=>{if(backend===child)backend=null;resolve();});child.kill('SIGTERM');
 });
}
async function waitReady(child) {
 for(let attempt=0;attempt<100&&!stopping;attempt++){
  if(child.exitCode!==null || child.signalCode!==null)return false;
  const ready=await new Promise(resolve=>{const req=http.get({hostname:'127.0.0.1',port:backendPort,path:'/api/garmin/status',timeout:500},res=>{res.resume();resolve(res.statusCode===200)});req.on('error',()=>resolve(false));req.on('timeout',()=>req.destroy());});
  if(ready)return true;
  await new Promise(resolve=>setTimeout(resolve,100));
 }
 return false;
}
async function rebuild() {
 if(stopping)return;
 if(busy){queued=true;return;}
 busy=true;
 const binary=path.join(temp,`kinisi-${revision+1}`);
 console.log('\nBuilding React…');
 const uiCode=await new Promise(resolve=>{
  build=spawn('npm',['run','build','--prefix','frontend'],{cwd:root,stdio:'inherit'});
  build.once('error',error=>{console.error('Could not start npm:',error.message);resolve(-1)});
  build.once('exit',code=>resolve(code));
 });
 build=null;
 if(uiCode!==0||stopping){if(!stopping)console.error('Frontend build failed; keeping the previous server running.');busy=false;if(queued&&!stopping){queued=false;rebuild();}return;}
 console.log('\nBuilding Kinisi…');
 const code=await new Promise(resolve=>{
  build=spawn('go',['build','-o',binary,'./cmd/kinisi'],{cwd:root,stdio:'inherit'});
  build.once('error',error=>{console.error('Could not start Go:',error.message);resolve(-1)});
  build.once('exit',code=>resolve(code));
 });
 build=null;
 if(code===0&&!stopping){
  await stopBackend();
  if(!stopping){
   backend=spawn(binary,[],{cwd:root,stdio:'inherit',env:{...process.env,KINISI_ADDR:`127.0.0.1:${backendPort}`,KINISI_DEV_RELOAD:"1"}});
   backend.once('error',error=>console.error('Could not start Kinisi:',error.message));
   const child=backend;
   child.once('exit',(code,signal)=>{if(!stopping&&!intentionalStops.has(child))console.error(`Kinisi stopped (${signal||code}). Save a file to retry.`)});
   if(await waitReady(child)){revision++;console.log(`Development server: http://127.0.0.1:${port}`);}
   else if(!stopping)console.error('Kinisi did not become ready. Save a file to retry.');
  }
 }else if(!stopping)console.error('Build failed; keeping the previous server running.');
 busy=false;
 if(queued&&!stopping){queued=false;rebuild();}
}
function schedule(filename){
 if(filename && String(filename).startsWith('web/static/react/'))return;
 if(filename && !/\.(go|sql|html|css|js|jsx|json)$/.test(String(filename)))return;
 clearTimeout(timer);timer=setTimeout(rebuild,250);
}
function proxy(req,res){
 if(req.url==='/__kinisi_dev_version'){res.writeHead(200,{'Content-Type':'text/plain','Cache-Control':'no-store'});res.end(String(revision));return;}
 if(!backend){res.writeHead(503,{'Content-Type':'text/plain','Retry-After':'1'});res.end('Kinisi is building. Refresh in a moment.');return;}
 const headers={...req.headers,'accept-encoding':'identity'};
 const upstream=http.request({hostname:'127.0.0.1',port:backendPort,path:req.url,method:req.method,headers},response=>{
  if(req.method==='GET' && (req.url==='/' || req.url.startsWith('/?')) && response.statusCode===200 && response.headers['content-type']?.includes('text/html')){
   const parts=[];response.on('data',part=>parts.push(part));response.on('end',()=>{const html=Buffer.concat(parts).toString('utf8').replace('</body>',`${client}</body>`);const output={...response.headers,'cache-control':'no-store'};delete output['content-length'];res.writeHead(response.statusCode,output);res.end(html);});
  }else{res.writeHead(response.statusCode,response.headers);response.pipe(res);}
 });
 upstream.on('error',()=>{if(!res.headersSent)res.writeHead(503,{'Content-Type':'text/plain','Retry-After':'1'});res.end('Kinisi is restarting. Try again in a moment.');});
 req.pipe(upstream);
}
async function shutdown(){
 if(stopping)return;stopping=true;clearTimeout(timer);for(const watcher of watchers)watcher.close();server.close();if(build)build.kill('SIGTERM');await stopBackend();rmSync(temp,{recursive:true,force:true});
}
const server=http.createServer(proxy);
server.on('error',error=>{console.error(`Could not start the dev server on 127.0.0.1:${port}: ${error.message}`);shutdown().finally(()=>process.exit(1));});
process.on('SIGINT',()=>shutdown().finally(()=>process.exit(0)));
process.on('SIGTERM',()=>shutdown().finally(()=>process.exit(0)));
backendPort=await reservePort();
for(const dir of ['cmd','internal','frontend/src'])watchers.push(watch(path.join(root,dir),{recursive:true},(_,filename)=>schedule(filename)));
server.listen(port,'127.0.0.1',()=>rebuild());
