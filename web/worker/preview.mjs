import {createServer} from 'node:http';
import {Readable} from 'node:stream';
import worker from '../dist/server/index.js';
import {localEnv} from './local-db.mjs';
const env=localEnv();
const arg=(name)=>{const i=process.argv.indexOf(name);return i<0?null:process.argv[i+1]};
createServer(async (req,res)=>{
  try {
    const method=req.method;
    const body=method==='GET'||method==='HEAD'?{}:{body:Readable.toWeb(req),duplex:'half'};
    const answer=await worker.fetch(new Request('http://'+req.headers.host+req.url,{method,headers:req.headers,...body}),env);
    res.writeHead(answer.status,Object.fromEntries(answer.headers));
    if (answer.body) Readable.fromWeb(answer.body).pipe(res); else res.end();
  } catch { res.writeHead(500);res.end('Error en la vista previa'); }
}).listen(Number(arg('--port')||process.env.PORT||4173),arg('--host')||'0.0.0.0');
