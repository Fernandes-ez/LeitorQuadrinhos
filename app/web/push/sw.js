// Recebe as notificações push. Fica só no escopo push/, sem guardar nem
// interceptar nada do app.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

const janelas = () =>
  self.clients.matchAll({ type: 'window', includeUncontrolled: true });

self.addEventListener('push', (event) => {
  let aviso = {};
  try {
    aviso = event.data.json();
  } catch (_) {
    // Sem conteúdo legível, ainda é preciso mostrar algo.
  }
  event.waitUntil((async () => {
    const destino = aviso.destino || 'avisos';
    // Quem está com o app na frente já vê a mensagem chegar. O Safari retira a
    // permissão de quem recebe sem mostrar, então lá ela aparece sempre.
    const podeCalar = /Chrome|Firefox/.test(self.navigator.userAgent);
    if (
      podeCalar && destino.startsWith('chat:') &&
      (await janelas()).some((j) => j.focused)
    ) return;
    await self.registration.showNotification(
      aviso.titulo || 'Alexandria Comics',
      {
        body: aviso.corpo || 'Há novidades no clube.',
        icon: new URL('../icons/Icon-192.png', self.registration.scope).href,
        badge: new URL('badge.png', self.registration.scope).href,
        tag: aviso.marca || 'avisos',
        renotify: true,
        data: { destino },
      },
    );
  })());
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const destino = event.notification.data?.destino || 'avisos';
  event.waitUntil((async () => {
    const [janela] = await janelas();
    if (janela) {
      janela.postMessage({ destino });
      await janela.focus();
      return;
    }
    const url = new URL('../', self.registration.scope);
    url.searchParams.set('abrir', destino);
    await self.clients.openWindow(url.href);
  })());
});
