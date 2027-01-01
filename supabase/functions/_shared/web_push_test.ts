import { ApplicationServer, generateVapidKeys } from 'jsr:@negrel/webpush@0.5.0';

import { cifrar } from './web_push.ts';

const base64url = (b: ArrayBuffer | Uint8Array<ArrayBuffer>) =>
  btoa(String.fromCharCode(...new Uint8Array(b)))
    .replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');

Deno.test('a mensagem cabe no que o Android aceita', async () => {
  const par = await crypto.subtle.generateKey(
    { name: 'ECDH', namedCurve: 'P-256' },
    true,
    ['deriveBits'],
  );
  const servidor = await ApplicationServer.new({
    contactInformation: 'https://exemplo.com',
    vapidKeys: await generateVapidKeys(),
  });
  const cifrada = await cifrar(servidor, {
    endpoint: 'https://exemplo.com/',
    keys: {
      p256dh: base64url(await crypto.subtle.exportKey('raw', par.publicKey)),
      auth: base64url(crypto.getRandomValues(new Uint8Array(16))),
    },
  }, 'ç'.repeat(600));
  // O bloco vem declarado logo depois do sal de 16 bytes.
  const bloco = new DataView(cifrada).getUint32(16);
  if (bloco !== 4096) throw new Error(`bloco de ${bloco}`);
  if (cifrada.byteLength > 4096) throw new Error('mensagem grande demais');
});
