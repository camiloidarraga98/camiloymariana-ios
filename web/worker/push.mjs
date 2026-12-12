// Dedicated SQLite Durable Object. No token, recipient ID or alert content is
// ever sent over the public catalog APIs, WebSocket or client status endpoint.
const pushTopic='co.camiloymariana.mercado.private';
const pushTeam='AYHVYN8BJF';
const pushBase='/api/avisos';
const minute=60_000;
const day=1440*minute;
const cooldown=2*minute;
const limitPerDay=12;
const pushID=/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const pushJSON=(value,status=200)=>Response.json(value,{status,headers:{
  'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff',
  'Cross-Origin-Resource-Policy':'same-origin'
}});
const pushFailure=(error,status)=>pushJSON({error},status);
const unavailable=()=>pushFailure('Los avisos todavía no están disponibles.',503);
const disabled=()=>pushJSON({ready:false,subscribed:false,retryAfter:0});
const pushBytes=s=>new TextEncoder().encode(s);
const pushBase64=bytes=>btoa(String.fromCharCode(...bytes)).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
const pushDigest=async text=>pushBase64(new Uint8Array(await crypto.subtle.digest('SHA-256',pushBytes(text))));
const pushSegment=value=>pushBase64(pushBytes(JSON.stringify(value)));
const pushConfigured=env=>/^[A-Z0-9]{10}$/.test(env.APNS_KEY_ID??'') && !!env.APNS_PRIVATE_KEY;

export async function notifications(request,env) {
  const {pathname,origin,search}=new URL(request.url);
  const {headers,method}=request;
  const device=pathname===pushBase+'/registro';
  const status=pathname===pushBase && method==='GET';
  if (search || ![pushBase,pushBase+'/registro',pushBase+'/resultado'].includes(pathname))
    return pushFailure('Ruta no encontrada.',404);
  if (!status && method!=='POST' && !(device && method==='DELETE')) return pushFailure('Método no admitido.',405);
  if (headers.has('Origin') && (headers.get('Origin')!==origin || device))
    return pushFailure('Origen no admitido.',403);
  if (headers.has('Sec-Fetch-Site') && headers.get('Sec-Fetch-Site')!=='same-origin')
    return pushFailure('Origen no admitido.',403);
  if (!device && method==='POST' && headers.get('Origin')!==origin)
    return pushFailure('Envía desde el panel de avisos.',403);
  if (!env.PUSH || (!pushConfigured(env) && method!=='DELETE')) return status?disabled():unavailable();
  try {
    return await env.PUSH.getByName('mercado-ios-production').fetch(request);
  } catch { return status?disabled():unavailable(); }
}

// ES256 provider tokens stay on the Worker. Apple requires a production
// entitlement for TestFlight. This service never sends to the sandbox or JAC.
async function providerToken(env,now) {
  const pem=env.APNS_PRIVATE_KEY.replaceAll('\\n','\n').trim();
  if (!pem.startsWith('-----BEGIN PRIVATE KEY-----') || !pem.endsWith('-----END PRIVATE KEY-----')) throw Error();
  const key=await crypto.subtle.importKey('pkcs8',Uint8Array.from(atob(
    pem.replace('-----BEGIN PRIVATE KEY-----','').replace('-----END PRIVATE KEY-----','').replace(/\s/g,'')
  ),c=>c.charCodeAt(0)),{name:'ECDSA',namedCurve:'P-256'},false,['sign']);
  const data=pushSegment({alg:'ES256',kid:env.APNS_KEY_ID})+'.'+pushSegment({iss:pushTeam,iat:Math.floor(now/1000)});
  const signature=await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},key,pushBytes(data));
  return data+'.'+pushBase64(new Uint8Array(signature));
}

async function sendAlert(row,auth) {
  try {
    const response=await fetch('https://api.push.apple.com/3/device/'+row.token,{
      method:'POST',redirect:'manual',signal:AbortSignal.timeout(10000),
      headers:{'authorization':'bearer '+auth,'apns-topic':pushTopic,'apns-push-type':'alert',
        'apns-priority':'10','apns-collapse-id':row.job,'apns-id':row.job,
        'apns-expiration':String(Math.floor((row.created+60*minute)/1000)),'content-type':'application/json'},
      body:JSON.stringify({aps:{alert:{title:row.title,subtitle:'Aviso público de Mercado',body:row.message},
        sound:'default','thread-id':'mercado'},marketNotice:true})
    });
    if (response.status===200) return 'accepted';
    const reason=(await response.json().catch(()=>({})))?.reason;
    if (response.status===410 || (response.status===400 && ['BadDeviceToken','DeviceTokenNotForTopic'].includes(reason)))
      return 'expired';
    if (response.status===403 && reason==='ExpiredProviderToken') return 'renew';
    if (response.status===429 || response.status>=500) return 'retry';
    return 'failed';
  } catch { return 'retry'; }
}

const pushSchema=`
  CREATE TABLE IF NOT EXISTS devices (
    owner TEXT PRIMARY KEY, token TEXT NOT NULL UNIQUE, updated INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS alerts (
    id TEXT PRIMARY KEY, created INTEGER NOT NULL, digest TEXT NOT NULL,
    title TEXT, message TEXT, total INTEGER NOT NULL, accepted INTEGER DEFAULT 0, failed INTEGER DEFAULT 0
  );
  CREATE TABLE IF NOT EXISTS deliveries (
    job TEXT NOT NULL, owner TEXT NOT NULL, due INTEGER NOT NULL, attempts INTEGER DEFAULT 0,
    PRIMARY KEY(job,owner)
  );
  CREATE INDEX IF NOT EXISTS due_deliveries ON deliveries(due);
  CREATE TABLE IF NOT EXISTS register_limits (bucket TEXT PRIMARY KEY, hits INTEGER NOT NULL, expires INTEGER NOT NULL);
`;
const pushText=(s,max)=>typeof s==='string' && s.trim().length>0 && [...s.trim()].length<=max &&
  !/[\u0000-\u0009\u000B-\u001F\u007F\u202A-\u202E\u2066-\u2069]/u.test(s);
const validShape=(body,keys)=>body && typeof body==='object' && !Array.isArray(body) &&
  Object.keys(body).length===keys.length && keys.every(k=>Object.hasOwn(body,k));

export class PushHub {
  constructor(ctx,env) {
    this.storage=ctx.storage;
    this.env=env;
    this.exec=(...args)=>this.storage.sql.exec(...args);
    this.one=(...args)=>this.exec(...args).toArray()[0];
    this.exec(pushSchema);
  }
  async auth() {
    const now=Date.now();
    if (!this.jwt || this.jwtUntil<=now) {
      this.jwt=await providerToken(this.env,now);
      this.jwtUntil=now+45*minute;
    }
    return this.jwt;
  }
  limits(now) {
    const stats=this.one('SELECT count(*) AS n,max(created) AS latest,min(created) AS oldest FROM alerts WHERE created>?',now-day);
    const next=stats.n>=limitPerDay ? stats.oldest+day : (stats.latest??0)+cooldown;
    return Math.max(0,Math.ceil((next-now)/1000));
  }
  summary(job) {
    const {total,accepted,failed}=job;
    return {accepted,failed,pending:total-accepted-failed};
  }
  async fetch(request) {
    const {pathname}=new URL(request.url);
    const now=Date.now();
    if (request.method==='GET') {
      try { await this.auth(); } catch { return disabled(); }
      return pushJSON({ready:true,subscribed:!!this.one('SELECT 1 FROM devices LIMIT 1'),retryAfter:this.limits(now)});
    }
    const input=await readJSON(request,2048);
    if (input instanceof Response) return input;
    if (pathname===pushBase+'/registro') return this.register(request,input,now);
    if (typeof input?.id!=='string' || !pushID.test(input.id)) return pushFailure('Falta el identificador del aviso.',400);
    const id=input.id.toLowerCase();
    if (pathname===pushBase+'/resultado') {
      const alert=this.one('SELECT * FROM alerts WHERE id=?',id);
      return alert ? pushJSON(this.summary(alert)) : pushFailure('No se encontró este envío.',404);
    }
    if (!validShape(input,['id','title','message','confirmed']) || input.confirmed!==true ||
        !pushText(input.title,60) || !pushText(input.message,240) || input.title.includes('\n'))
      return pushFailure('Revisa el título y el mensaje antes de confirmar.',400);
    try { await this.auth(); } catch { return unavailable(); }
    const title=input.title.trim(), message=input.message.trim();
    const digest=await pushDigest(JSON.stringify([title,message]));
    // Schedule before committing so a failed alarm write can never strand a job.
    const next=await this.storage.getAlarm();
    if (next==null || next>now+100) await this.storage.setAlarm(now+100);
    return this.storage.transactionSync(()=>{
      const previous=this.one('SELECT * FROM alerts WHERE id=?',id);
      if (previous) return previous.digest===digest ? pushJSON(this.summary(previous))
        : pushFailure('Ese envío ya se confirmó con otro mensaje.',409);
      const total=this.one('SELECT count(*) AS n FROM devices').n;
      if (!total) return pushFailure('Aún no hay iPhone suscritos.',409);
      const repeat=this.one('SELECT created FROM alerts WHERE digest=? AND created>?',digest,now-10*minute);
      const retryAfter=Math.max(this.limits(now),repeat?Math.ceil((repeat.created+10*minute-now)/1000):0);
      if (retryAfter>0) return pushJSON({error:'Espera antes de enviar otro aviso.',retryAfter},429);
      this.exec('INSERT INTO alerts(id,created,digest,title,message,total) VALUES(?,?,?,?,?,?)',id,now,digest,title,message,total);
      this.exec('INSERT INTO deliveries(job,owner,due) SELECT ?,owner,? FROM devices',id,now);
      return pushJSON({pending:total,accepted:0,failed:0},202);
    });
  }
  async register(request,input,now) {
    const remove=request.method==='DELETE';
    if (!validShape(input,remove?['key']:['key','token']) || typeof input.key!=='string' || !/^[a-f0-9]{64}$/.test(input.key))
      return pushFailure('Registro inválido.',400);
    const owner=await pushDigest(input.key);
    if (remove) {
      this.forget(owner);
      return new Response(null,{status:204});
    }
    if (typeof input.token!=='string' || !/^(?:[a-f0-9]{2}){16,128}$/.test(input.token))
      return pushFailure('Registro inválido.',400);
    try { await this.auth(); } catch { return unavailable(); }
    const bucket=await pushDigest(Math.floor(now/minute)+'/'+(request.headers.get('cf-connecting-ip')??'local'));
    return this.storage.transactionSync(()=>{
      this.exec('DELETE FROM register_limits WHERE expires<?',now);
      this.exec('INSERT INTO register_limits VALUES(?,1,?) ON CONFLICT(bucket) DO UPDATE SET hits=hits+1',bucket,now+minute);
      if (this.one('SELECT hits FROM register_limits WHERE bucket=?',bucket).hits>60)
        return pushFailure('Intenta de nuevo en un momento.',429);
      const previous=this.one('SELECT owner FROM devices WHERE token=?',input.token);
      if (previous && previous.owner!==owner) this.forget(previous.owner);
      this.exec('INSERT INTO devices VALUES(?,?,?) ON CONFLICT(owner) DO UPDATE SET token=excluded.token,updated=excluded.updated',
        owner,input.token,now);
      return new Response(null,{status:204});
    });
  }
  forget(owner) {
    this.exec('DELETE FROM devices WHERE owner=?',owner);
    // Pending recipients are snapshots. A later opt-in should not revive old alerts.
    this.exec('UPDATE alerts SET failed=failed+1 WHERE id IN (SELECT job FROM deliveries WHERE owner=?)',owner);
    this.exec('DELETE FROM deliveries WHERE owner=?',owner);
    this.cleanup();
  }
  cleanup() {
    this.exec('UPDATE alerts SET title=NULL,message=NULL WHERE title IS NOT NULL AND total=accepted+failed');
    this.exec('DELETE FROM alerts WHERE title IS NULL AND created<?',Date.now()-day);
  }
  async alarm() {
    // One bounded batch per alarm keeps larger audiences independent of HTTP timeouts.
    const now=Date.now();
    const rows=this.exec(`SELECT d.*,a.title,a.message,a.created,t.token FROM deliveries d
      JOIN alerts a ON a.id=d.job JOIN devices t ON t.owner=d.owner WHERE d.due<=? ORDER BY d.due LIMIT 16`,now).toArray();
    if (rows.length) {
      await this.storage.setAlarm(now+60_000);
      const auth=await this.auth().catch(()=>null);
      for (let i=0;i<rows.length;i+=4) {
        await Promise.all(rows.slice(i,i+4).map(async row=>{
          if (!this.one('SELECT 1 FROM deliveries d JOIN devices t ON t.owner=d.owner WHERE job=? AND d.owner=? AND token=?',row.job,row.owner,row.token)) return;
          const result=now-row.created>=60*minute ? 'failed' : auth ? await sendAlert(row,auth) : 'retry';
          this.storage.transactionSync(()=>{
            if (!this.one('SELECT 1 FROM deliveries WHERE job=? AND owner=?',row.job,row.owner)) return;
            if (result==='renew') this.jwt=null;
            if (['retry','renew'].includes(result) && row.attempts<3) {
              this.exec('UPDATE deliveries SET attempts=attempts+1,due=? WHERE job=? AND owner=?',
                Date.now()+[15_000,60_000,300_000][row.attempts],row.job,row.owner);
              return;
            }
            this.exec('DELETE FROM deliveries WHERE job=? AND owner=?',row.job,row.owner);
            this.exec('UPDATE alerts SET accepted=accepted+?,failed=failed+? WHERE id=?',
              result==='accepted'?1:0,result==='accepted'?0:1,row.job);
            if (result==='expired' && this.one('SELECT 1 FROM devices WHERE owner=? AND token=?',row.owner,row.token)) this.forget(row.owner);
          });
        }));
      }
    }
    this.cleanup();
    const next=this.one('SELECT min(due) AS due FROM deliveries').due;
    if (next!=null) await this.storage.setAlarm(Math.max(Date.now()+100,next));
    else if (this.one('SELECT 1 FROM alerts LIMIT 1')) await this.storage.setAlarm(Date.now()+day);
  }
}
