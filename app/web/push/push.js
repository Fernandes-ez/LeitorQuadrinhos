// Ponte entre o app e as notificações push do navegador.
(() => {
  const base = new URL('push/', document.baseURI);
  const suporta = 'serviceWorker' in navigator && 'PushManager' in window &&
    'Notification' in window;
  const apple = /iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
  const instalado = navigator.standalone === true ||
    matchMedia('(display-mode: standalone)').matches;

  // Tela pedida pelo toque em uma notificação, até o app buscar.
  let destino = null;
  let aoAbrir = null;
  const entregar = (d) => {
    if (aoAbrir) aoAbrir(d);
    else destino = d;
  };

  const url = new URL(location.href);
  if (url.searchParams.has('abrir')) {
    destino = url.searchParams.get('abrir');
    url.searchParams.delete('abrir');
    history.replaceState(history.state, '', url);
  }
  if (suporta) {
    navigator.serviceWorker.addEventListener('message', (e) => {
      if (e.data?.destino) entregar(e.data.destino);
    });
    navigator.serviceWorker.startMessages();
  }

  const bytes = (b64) =>
    Uint8Array.from(
      atob(b64.replace(/-/g, '+').replace(/_/g, '/')),
      (c) => c.charCodeAt(0),
    );
  const mesmaChave = (a, b) =>
    a && a.byteLength === b.length &&
    new Uint8Array(a).every((v, i) => v === b[i]);

  // `ready` só vale para o escopo da página, e este é outro.
  const ativar = async () => {
    const reg = await navigator.serviceWorker.register(new URL('sw.js', base), {
      scope: base.pathname,
      updateViaCache: 'none',
    });
    const sw = reg.active || reg.waiting || reg.installing;
    if (sw.state !== 'activated') {
      await new Promise((ok, erro) => {
        sw.addEventListener('statechange', () => {
          if (sw.state === 'activated') ok();
          if (sw.state === 'redundant') erro(new Error('sw redundant'));
        });
      });
    }
    return reg;
  };

  window.alexandriaPush = {
    // 'permitido', 'perguntar', 'bloqueado', 'instalar' ou 'indisponivel'.
    estado() {
      if (!suporta) return apple && !instalado ? 'instalar' : 'indisponivel';
      return { granted: 'permitido', denied: 'bloqueado' }[
        Notification.permission
      ] ?? 'perguntar';
    },
    async pedirPermissao() {
      return (await Notification.requestPermission()) === 'granted';
    },
    async inscrever(chave) {
      const reg = await ativar();
      const aplicacao = bytes(chave);
      let sub = await reg.pushManager.getSubscription();
      if (sub && !mesmaChave(sub.options.applicationServerKey, aplicacao)) {
        await sub.unsubscribe();
        sub = null;
      }
      sub ??= await reg.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: aplicacao,
      });
      return JSON.stringify(sub);
    },
    async cancelar() {
      if (!suporta) return;
      const reg = await navigator.serviceWorker.getRegistration(base);
      await (await reg?.pushManager.getSubscription())?.unsubscribe();
    },
    ouvir(f) {
      aoAbrir = f;
      if (destino) f(destino);
      destino = null;
    },
  };
})();
