import { encrypt } from 'jsr:@negrel/http-ece@0.7.0';
import {
  type ApplicationServer,
  exportApplicationServerKey,
  PushMessageError,
  type PushSubscription,
  Urgency,
} from 'jsr:@negrel/webpush@0.5.0';

/**
 * Tamanho de bloco declarado na mensagem. O envio da própria biblioteca usa
 * 65536: os navegadores aceitam, mas o Android descarta tudo acima de 4096.
 */
const BLOCO = 4096;

/** Cifra o texto para o aparelho, como pede a RFC 8291. */
export async function cifrar(
  servidor: ApplicationServer,
  inscricao: PushSubscription,
  texto: string,
): Promise<ArrayBuffer> {
  const aparelho = servidor.subscribe(inscricao);
  const segredo = await crypto.subtle.importKey(
    'raw',
    await aparelho.getEcdhSecret(),
    'HKDF',
    false,
    ['deriveBits'],
  );
  const chave = await crypto.subtle.deriveBits(
    {
      name: 'HKDF',
      hash: 'SHA-256',
      salt: aparelho.authSecret(),
      info: new Uint8Array(await aparelho.getKeyInfo()),
    },
    segredo,
    256,
  );
  return await encrypt(new TextEncoder().encode(texto).buffer, chave, {
    header: { keyid: await servidor.getPublicKeyRaw(), rs: BLOCO },
  });
}

/** Entrega o texto ao serviço de push do aparelho. */
export async function enviarPush(
  servidor: ApplicationServer,
  inscricao: PushSubscription,
  texto: string,
  validadeS: number,
): Promise<void> {
  const chavePublica = await exportApplicationServerKey(servidor.vapidKeys);
  const token = await servidor.subscribe(inscricao).forgeVapidToken();
  const resposta = await fetch(inscricao.endpoint, {
    method: 'POST',
    headers: {
      'Content-Encoding': 'aes128gcm',
      'Content-Type': 'application/octet-stream',
      Urgency: Urgency.High,
      TTL: String(validadeS),
      Authorization: `vapid t=${token}, k=${chavePublica}`,
    },
    body: await cifrar(servidor, inscricao, texto),
  });
  if (!resposta.ok) throw new PushMessageError(resposta);
  await resposta.body?.cancel();
}
