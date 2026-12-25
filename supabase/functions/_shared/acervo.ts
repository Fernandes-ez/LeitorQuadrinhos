export interface DriveItem {
  id: string;
  name: string;
  mimeType: string;
  size?: string;
  shortcutDetails?: {
    targetId?: string;
    targetMimeType?: string;
  };
}

export const FOLDER_MIME = 'application/vnd.google-apps.folder';
export const SHORTCUT_MIME = 'application/vnd.google-apps.shortcut';

const FILES_API = 'https://www.googleapis.com/drive/v3/files';
const SHORTCUT_LOOKUPS = 10;
const TENTATIVAS_EXTRAS = 2;

class DriveError extends Error {
  constructor(readonly semAcesso: boolean, message: string) {
    super(message);
  }
}

/**
 * Leitura das pastas do acervo em uma varredura, seguindo atalhos.
 *
 * Um atalho cujo destino não abre fica de fora sem interromper o resto, e a
 * pasta é marcada como incompleta para o catálogo não apagar o que já tinha
 * (apagar um capítulo leva junto o progresso de leitura dos membros).
 */
export class Acervo {
  /** Atalhos cujo destino a conta de serviço não consegue abrir. */
  readonly atalhosSemAcesso: string[] = [];

  /** Pastas alcançadas por atalho, com o nome para o aviso. */
  private readonly ligadas = new Map<string, string>();
  private readonly incompletas = new Set<string>();

  constructor(private readonly accessToken: string) {}

  /** Falta algo nesta pasta porque um atalho dentro dela não abriu. */
  estaIncompleta(folderId: string): boolean {
    return this.incompletas.has(folderId);
  }

  /** Itens da pasta, ou null se ela veio de um atalho e não abre. */
  async listar(folderId: string): Promise<DriveItem[] | null> {
    const nome = this.ligadas.get(folderId);
    try {
      const raws = await this.listarPaginas(folderId);
      // Vazia pode ser vazia mesmo ou sem acesso: confere antes de acreditar.
      if (raws.length === 0 && nome !== undefined) {
        await this.buscar(folderId, 'id');
      }
      return await this.resolver(folderId, raws, nome !== undefined);
    } catch (err) {
      if (nome === undefined || !(err instanceof DriveError) || !err.semAcesso) {
        throw err;
      }
      this.avisar(nome);
      return null;
    }
  }

  private avisar(nome: string) {
    if (!this.atalhosSemAcesso.includes(nome)) this.atalhosSemAcesso.push(nome);
  }

  private async listarPaginas(folderId: string): Promise<DriveItem[]> {
    const raws: DriveItem[] = [];
    let pageToken: string | undefined;
    do {
      const params = new URLSearchParams({
        q: `'${folderId}' in parents and trashed = false`,
        fields:
          'nextPageToken, files(id, name, mimeType, size, shortcutDetails)',
        pageSize: '1000',
        supportsAllDrives: 'true',
        includeItemsFromAllDrives: 'true',
      });
      if (pageToken) params.set('pageToken', pageToken);
      const json = await this.pedir(`${FILES_API}?${params}`, folderId);
      raws.push(...((json.files ?? []) as DriveItem[]));
      pageToken = json.nextPageToken as string | undefined;
    } while (pageToken);
    return raws;
  }

  private async resolver(
    folderId: string,
    raws: DriveItem[],
    ligada: boolean,
  ): Promise<DriveItem[]> {
    const itens: (DriveItem | null)[] = [];
    for (let i = 0; i < raws.length; i += SHORTCUT_LOOKUPS) {
      const lote = raws.slice(i, i + SHORTCUT_LOOKUPS);
      itens.push(
        ...(await Promise.all(
          lote.map((raw) => this.resolverItem(folderId, raw, ligada)),
        )),
      );
    }

    // O mesmo arquivo duas vezes na pasta faria o banco recusar o lote inteiro.
    const vistos = new Set<string>();
    return itens.filter((item): item is DriveItem => {
      if (!item || vistos.has(item.id)) return false;
      vistos.add(item.id);
      return true;
    });
  }

  private async resolverItem(
    folderId: string,
    raw: DriveItem,
    ligada: boolean,
  ): Promise<DriveItem | null> {
    const alvo = raw.shortcutDetails;
    if (raw.mimeType !== SHORTCUT_MIME || !alvo?.targetId) {
      if (ligada && raw.mimeType === FOLDER_MIME) {
        this.ligadas.set(raw.id, raw.name);
      }
      return raw;
    }

    const id = alvo.targetId;
    if (alvo.targetMimeType === FOLDER_MIME) {
      this.ligadas.set(id, raw.name);
      return { id, name: raw.name, mimeType: FOLDER_MIME };
    }

    // O atalho não informa o tamanho do arquivo de destino.
    try {
      const destino = await this.buscar(id, 'id, name, mimeType, size');
      return {
        id,
        name: /\.[a-z0-9]{2,5}$/i.test(raw.name) ? raw.name : destino.name,
        mimeType: destino.mimeType,
        size: destino.size,
      };
    } catch (err) {
      if (!(err instanceof DriveError) || !err.semAcesso) throw err;
      this.avisar(raw.name);
      this.incompletas.add(folderId);
      return null;
    }
  }

  private async buscar(id: string, fields: string): Promise<DriveItem> {
    const params = new URLSearchParams({ fields, supportsAllDrives: 'true' });
    const json = await this.pedir(
      `${FILES_API}/${encodeURIComponent(id)}?${params}`,
      id,
    );
    return json as unknown as DriveItem;
  }

  private async pedir(
    url: string,
    id: string,
  ): Promise<Record<string, unknown>> {
    for (let tentativa = 0; ; tentativa++) {
      const res = await fetch(url, {
        headers: { Authorization: `Bearer ${this.accessToken}` },
      });
      if (res.ok) return await res.json();

      const texto = await res.text();
      // 403 também significa "pedidos demais", que não é falta de acesso.
      const excesso = res.status === 429 ||
        (res.status === 403 && /rateLimit|quota/i.test(texto));
      if ((excesso || res.status >= 500) && tentativa < TENTATIVAS_EXTRAS) {
        await new Promise((ok) => setTimeout(ok, 500 * 3 ** tentativa));
        continue;
      }
      throw new DriveError(
        res.status === 404 || (res.status === 403 && !excesso),
        `Drive API (${id}): ${res.status} ${texto}`,
      );
    }
  }
}
