// Development-only stand-in for the service binding. Reset on every restart.
// No fetches, file persistence, real receipts or Cloudflare credentials here.
export function localMarket() {
  const state={revision:0, ledger:{history:[],draft:null,references:[]}, inventory:{stock:{},reports:[]}};
  const {ledger,inventory}=state;
  const waiters=new Set();
  const conflict=()=>Response.json({},{status:409});
  return {async fetch(request) {
    if (request.method==='GET') {
      const unchanged=()=>request.headers.get('if-none-match')==='"'+state.revision+'"';
      if (unchanged() && request.headers.get('prefer')==='wait=8') {
        await new Promise(resolve=>{
          function done() {
            clearTimeout(timer);
            request.signal.removeEventListener('abort', done);
            waiters.delete(done);
            resolve();
          }
          const timer=setTimeout(done,8000);
          waiters.add(done);
          request.signal.addEventListener('abort',done,{once:true});
        });
      }
      if (unchanged()) return new Response(null,{status:304});
    } else {
      const cmd=await request.json();
      if (cmd.revision!==state.revision) return conflict();
      const draft=ledger.draft;
      switch(cmd.kind) {
        case 'cart':
          ledger.draft=cmd.draft??null;
          ledger.references=cmd.references;
          break;
        case 'line': {
          const item=draft?.lines.find(p=>p.id===cmd.productID);
          if (!item || !['checked','quantity'].includes(cmd.field)) return conflict();
          item[cmd.field]=cmd.after;
          break;
        }
        case 'finish': {
          if (!draft || draft.id!==cmd.purchase.id) return conflict();
          const order={...cmd.purchase,finishedAt:Date.now()/1000};
          ledger.history.unshift(order);
          for (const line of order.lines) inventory.stock[line.id]=order.id;
          ledger.draft=null;
          break;
        }
        case 'empty': {
          const {productID,purchaseID}=cmd;
          if (!Object.hasOwn(inventory.stock,productID) || inventory.stock[productID]!==purchaseID) return conflict();
          delete inventory.stock[productID];
          inventory.reports.push({id:cmd.eventID,productID,purchaseID,reportedAt:Date.now()/1000});
          break;
        }
        case 'undo': {
          const report=inventory.reports.find(r=>r.id===cmd.eventID);
          if (!report || report.undoneAt) return conflict();
          report.undoneAt=Date.now()/1000;
          inventory.stock[report.productID]=report.purchaseID;
          break;
        }
        default: return Response.json({},{status:400});
      }
      state.revision++;
      for (const wake of waiters) wake();
    }
    return Response.json(state,{headers:{ETag:'"'+state.revision+'"'}});
  }};
}
