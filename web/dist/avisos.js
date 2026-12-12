import {$,api,uuid} from './mercado.js?v=12';

export function noticePanel() {
  const path='/api/avisos';
  let active=false,revision=0,timer,canSend=false,busy=false,review;
  const submit=$('send-push');
  const status=(text,warn=false)=>{
    $('push-state').textContent=text;
    $('push-state').dataset.warning=String(warn);
  };
  function preview() {
    $('sample-title').textContent=$('push-title').value.trim() || 'Título del aviso';
    $('sample-body').textContent=$('push-message').value.trim() || 'Aquí se verá tu mensaje.';
    $('push-count').textContent=$('push-message').value.length+' / 240';
    submit.disabled=!canSend || busy || !$('push-title').value.trim() || !$('push-message').value.trim();
  }
  function edit() {
    review=null;
    $('push-fields').hidden=false;
    $('edit-push').hidden=true;
    $('refresh-push').hidden=canSend;
    submit.textContent='Revisar aviso';
    preview();
  }
  async function check() {
    if (busy) return;
    clearTimeout(timer);
    const tag=++revision;
    canSend=false;
    edit();
    status('Consultando el servicio…');
    try {
      const state=await api(path);
      if (!active || tag!==revision) return;
      if (!state.ready) status('El envío a iPhone aún no está activado. Puedes probar la vista previa.',true);
      else if (!state.subscribed) status('Aún no hay iPhone suscritos. Activa los avisos en la app para recibirlos.');
      else if (state.retryAfter>0) {
        status('Podrás enviar otro aviso en '+Math.ceil(state.retryAfter/60)+' min.');
        timer=setTimeout(check,state.retryAfter*1000);
      } else {
        canSend=true;
        status('Podrás revisar el aviso antes de enviarlo.');
      }
      edit();
    } catch {
      if (active && tag===revision) status('Sin conexión. Actualiza el estado para volver a intentarlo.',true);
    }
  }
  const result=async(tag,id,answer,checks=0)=>{
    if (!active || tag!==revision) return;
    const {pending,accepted,failed}=answer;
    status('Apple aceptó '+accepted+' de '+(accepted+failed+pending)+' envíos.'+
      (pending?' Pendientes de procesar en el servidor: '+pending+'.':'')+
      (failed?' Fallaron '+failed+'.':'')+' La entrega depende de cada iPhone.',failed>0);
    if (pending && checks<24) timer=setTimeout(async()=>{
      try { await result(tag,id,await api(path+'/resultado',{method:'POST',body:{id}}),checks+1); }
      catch { if (active && tag===revision) status('El servidor recibió el aviso. No se pudo actualizar el resultado.',true); }
    },2500);
  };
  $('push-form').oninput=preview;
  $('refresh-push').onclick=check;
  $('edit-push').onclick=check;
  $('push-form').onsubmit=async event=>{
    event.preventDefault();
    if (!canSend || busy || submit.disabled || !active) return;
    if (!review) {
      review={id:uuid(),title:$('push-title').value.trim(),message:$('push-message').value.trim(),confirmed:true};
      $('push-fields').hidden=true;
      $('edit-push').hidden=false;
      submit.textContent='Enviar a todos';
      status('Se enviará ahora a todos los iPhone suscritos. Esta acción no se puede deshacer.',true);
      $('edit-push').focus();
      return;
    }
    const tag=++revision;
    const body=review;
    busy=true;
    submit.disabled=true;
    $('edit-push').hidden=true;
    status('Enviando…');
    try {
      const response=await api(path,{method:'POST',body});
      if (!active || tag!==revision) return;
      canSend=false;
      $('push-form').reset();
      edit();
      await result(tag,body.id,response);
    } catch (error) {
      if (!active || tag!==revision) return;
      if (!error.status || error.status>=500) {
        // Keep the same idempotency key if the acknowledgement was lost.
        status('No se pudo confirmar el resultado. Reintentar usa el mismo envío.',true);
        submit.textContent='Reintentar envío';
        $('edit-push').hidden=false;
      } else {
        canSend=false;
        edit();
        status(error.message,true);
      }
    } finally {
      if (tag===revision) { busy=false; preview(); }
    }
  };
  return {
    open() { active=true; void check(); },
    close() { active=false; busy=false; revision++; clearTimeout(timer); review=null; }
  };
}
