// The socket carries only committed changes. Re-read after subscribing to cover
// the gap between the last HTTP read and opening (or resuming) the connection.
export function connectMarket({updateList, updateCatalog, updatePurchases, refresh, status}) {
  const url = new URL('/api/live', window.location.href);
  url.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:';
  let socket;
  let retry;
  let heartbeat;
  let timeout;
  let backoff = 1000;
  let live = false;
  let lastCheck = 0;

  function stop() {
    clearTimeout(retry);
    clearTimeout(timeout);
    clearInterval(heartbeat);
    const current = socket;
    socket = null;
    live = false;
    current?.close();
  }

  function reconnect() {
    stop();
    if (document.hidden || !navigator.onLine) {
      status('offline');
      return;
    }
    status('polling');
    retry = setTimeout(connect, backoff);
    backoff = Math.min(30000, backoff * 2);
  }

  function check(subscribed = false) {
    lastCheck = Date.now();
    refresh(subscribed);
  }

  function connect() {
    if (socket || document.hidden || !navigator.onLine) return;
    clearTimeout(retry);
    let channel;
    try { channel = new WebSocket(url); }
    catch { reconnect(); return; }
    socket = channel;
    timeout = setTimeout(reconnect, 8000);
    channel.onclose = () => { if (channel === socket) reconnect(); };
    channel.onmessage = event => {
      if (channel !== socket) return;
      if (event.data === 'pong') {
        clearTimeout(timeout);
        return;
      }
      let message;
      try { message = JSON.parse(event.data); }
      catch { reconnect(); return; }
      if (message.type === 'ready' && !live) {
        clearTimeout(timeout);
        backoff = 1000;
        live = true;
        status('live');
        check(true);
        heartbeat = setInterval(() => {
          if (channel.readyState !== WebSocket.OPEN) return reconnect();
          channel.send('ping');
          timeout = setTimeout(reconnect, 8000);
        }, 20000);
      } else if (message.type === 'list') {
        updateList(message.list);
      } else if (message.type === 'catalog') {
        updateCatalog();
      } else if (message.type === 'purchases') {
        updatePurchases?.();
      }
    };
  }

  function resume() {
    if (document.hidden || !navigator.onLine) return reconnect();
    connect();
    check();
  }

  window.addEventListener('online', resume);
  window.addEventListener('offline', reconnect);
  window.addEventListener('pagehide', stop);
  window.addEventListener('pageshow', event => { if (event.persisted) resume(); });
  window.addEventListener('focus', resume);
  document.addEventListener('visibilitychange', resume);
  setInterval(() => {
    if (!document.hidden && navigator.onLine && Date.now() - lastCheck >= (live ? 30000 : 2000)) check();
  }, 2000);
  resume();
}
