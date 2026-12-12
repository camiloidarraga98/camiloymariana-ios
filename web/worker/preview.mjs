import {createServer} from 'node:http';
import {Readable} from 'node:stream';
import {WebSocketServer, WebSocket} from 'ws';
import worker, {settingsStorage} from '../dist/server/index.js';
import {localEnv,localStorageSQL} from './local-db.mjs';
import {localMarket} from './local-market.mjs';
const env=localEnv();
env.MERCADO=localMarket();
const arg=(name)=>{const i=process.argv.indexOf(name);return i<0?null:process.argv[i+1]};
const room = new WebSocketServer({noServer: true, maxPayload: 128});
// Same worker, with an in-process room and SQLite in memory for local clients.
const settings=settingsStorage(localStorageSQL());
env.LIVE = {
  getByName() {
    return {
      async fetch(request, options) {
        if (request==='https://live.internal/settings') return settings(options.body && JSON.parse(options.body));
        if (options?.method !== 'POST') return Response.json({transport: 'websocket', room: 'local'});
        for (const client of room.clients) {
          if (client.readyState === WebSocket.OPEN) client.send(options.body);
        }
        return new Response(null, {status: 204});
      }
    };
  }
};
const server = createServer(async (req,res)=>{
  try {
    const controller=new AbortController();
    res.once('close',()=>controller.abort());
    const method=req.method;
    const body=method==='GET'||method==='HEAD'?{}:{body:Readable.toWeb(req),duplex:'half'};
    const answer=await worker.fetch(new Request('http://'+req.headers.host+req.url,{method,headers:req.headers,signal:controller.signal,...body}),env);
    res.writeHead(answer.status,Object.fromEntries(answer.headers));
    if (answer.body) Readable.fromWeb(answer.body).pipe(res); else res.end();
  } catch { res.writeHead(500);res.end('Error en la vista previa'); }
});
server.on('upgrade', (req, socket, head) => {
  const {origin, host} = req.headers;
  if (req.url !== '/api/live' || (origin && origin !== 'http://' + host)) {
    socket.destroy();
    return;
  }
  room.handleUpgrade(req, socket, head, client => {
    client.on('error', () => client.terminate());
    client.on('message', data => {
      if (data.toString() === 'ping') client.send('pong');
      else client.close(1008);
    });
    client.send('{"type":"ready"}');
  });
});
server.listen(Number(arg('--port') || process.env.PORT || 4173), arg('--host') || '0.0.0.0');
