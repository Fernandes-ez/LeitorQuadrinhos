import { Acervo, type DriveItem, FOLDER_MIME } from '../_shared/acervo.ts';
import { nomeDaSaga, nomeDoPersonagem } from '../_shared/nomes.ts';
import { emParalelo } from '../_shared/paralelo.ts';
import { type Contagem, contagemZerada } from '../_shared/partes.ts';

const PASTAS_JUNTAS = 6;
const CONSULTAS_JUNTAS = 4;
/** O banco devolve no máximo 1000 linhas por consulta. */
const LINHAS = 1000;
const PAIS_POR_CONSULTA = 50;

// Um comparador só: criar um a cada comparação estoura a CPU da função.
const { compare: ordenar } = new Intl.Collator(undefined, { numeric: true });

function findImageId(items: DriveItem[], prefix: string): string | null {
  const lower = prefix.toLowerCase();
  const exact = items.find(
    (item) =>
      item.mimeType !== FOLDER_MIME &&
      item.name.toLowerCase().startsWith(lower),
  );
  if (exact) return exact.id;

  const anyImage = items.find((item) => {
    if (item.mimeType === FOLDER_MIME) return false;
    const n = item.name.toLowerCase();
    return (
      n.endsWith('.jpg') ||
      n.endsWith('.jpeg') ||
      n.endsWith('.png') ||
      n.endsWith('.webp')
    );
  });
  return anyImage?.id ?? null;
}

const COMIC_EXTENSIONS = /\.(cbz|cbr|pdf|zip)$/i;

// Muitos arquivos chegam ao Drive sem extensão, ou com ela errada (.pdt).
// Nesses casos vale o tipo que o Drive reconheceu pelo conteúdo.
const RAR_MIMES = new Set([
  'application/x-rar',
  'application/x-rar-compressed',
  'application/vnd.rar',
  'application/x-cbr',
  'application/vnd.comicbook-rar',
]);
const COMIC_MIMES = new Set([
  'application/pdf',
  'application/zip',
  'application/x-zip-compressed',
  'application/x-cbz',
  'application/vnd.comicbook+zip',
  ...RAR_MIMES,
]);

function isComicFile(item: DriveItem): boolean {
  if (item.mimeType === FOLDER_MIME) return false;
  return COMIC_EXTENSIONS.test(item.name) || COMIC_MIMES.has(item.mimeType);
}

/** O app não abre RAR: ele espera virar .cbz para entrar no catálogo. */
function aguardaConversao(item: DriveItem): boolean {
  if (COMIC_EXTENSIONS.test(item.name)) return /\.cbr$/i.test(item.name);
  return RAR_MIMES.has(item.mimeType);
}

/** Só há arquivos à espera de conversão: a saga apareceria vazia. */
function soAguardando(items: DriveItem[]): boolean {
  return items.length > 0 && items.every(aguardaConversao);
}

function stripComicExtension(filename: string): string {
  // Também tira extensões digitadas errado (.pdt, .dpf). Em maiúsculas é parte
  // do número da edição: "20.HU" e "20" são histórias diferentes.
  return filename.replace(/\.(cbz|cbr|pdf|zip)$/i, '')
    .replace(/\.[a-z]{3}$/, '');
}

interface ComicWithPath {
  item: DriveItem;
  relativePath: string;
  subLabel: string;
}

async function listComicFilesRecursive(
  acervo: Acervo,
  folderId: string,
  depth = 0,
  prefix = '',
): Promise<
  { items: DriveItem[]; comics: ComicWithPath[]; completo: boolean } | null
> {
  const items = await acervo.listar(folderId);
  if (!items) return null;
  let completo = !acervo.estaIncompleta(folderId);
  const comics: ComicWithPath[] = items
    .filter(isComicFile)
    .map((item) => ({
      item,
      relativePath: prefix ? `${prefix}/${item.name}` : item.name,
      subLabel: prefix,
    }));

  // Suporta até 3 níveis extras dentro da saga (ex: Volumes / Edições / Arcos)
  if (depth < 3) {
    const subfolders = items
      .filter((i) => i.mimeType === FOLDER_MIME)
      .sort((a, b) =>
        ordenar(a.name, b.name)
      );
    for (const sub of subfolders) {
      const nextPrefix = prefix ? `${prefix} • ${sub.name}` : sub.name;
      const nested = await listComicFilesRecursive(
        acervo,
        sub.id,
        depth + 1,
        nextPrefix,
      );
      if (!nested?.completo) completo = false;
      if (nested) comics.push(...nested.comics);
    }
  }

  // O mesmo arquivo pode chegar por dois caminhos; o banco recusaria o lote.
  const vistos = new Set<string>();
  const unicos = comics.filter(
    (c) => !vistos.has(c.item.id) && vistos.add(c.item.id),
  );
  return { items, comics: unicos, completo };
}

function parseChapterNumber(filename: string, fallbackIndex: number): number {
  const match = filename.match(/(\d+)/);
  if (match) {
    const parsed = Number.parseInt(match[1], 10);
    if (!Number.isNaN(parsed)) return parsed;
  }
  return fallbackIndex;
}

/** Uma saga como está no Drive, com os capítulos já na ordem de leitura. */
interface SagaNoDrive {
  personagemKey: string;
  drive_folder_id: string;
  titulo: string;
  capa_drive_id: string | null;
  /** Ausente nas sagas formadas por arquivos soltos no personagem. */
  ordem_leitura?: number;
  capitulos: CapituloNoDrive[];
  /** Falta algo que não abriu: não dá para saber o que foi apagado. */
  completo: boolean;
}

interface CapituloNoDrive {
  drive_file_id: string;
  numero: number;
  titulo: string;
  tamanho_bytes: number | null;
  /** Está no Drive, mas ainda não pode entrar no catálogo. */
  aguarda: boolean;
}

interface PersonagemNoDrive {
  drive_folder_id: string;
  nome: string;
  icone_drive_id: string | null;
  /** Pastas de saga que existem no Drive, inclusive as que não abriram. */
  sagasAtivas: string[];
}

interface EditoraNoDrive {
  personagens: PersonagemNoDrive[];
  /** Inclui os personagens cuja pasta não abriu. */
  personagensAtivos: string[];
  sagas: SagaNoDrive[];
}

function emCapitulos(comics: ComicWithPath[]): CapituloNoDrive[] {
  const ordenados = [...comics].sort((a, b) =>
    ordenar(a.relativePath, b.relativePath)
  );
  const temSubpastas = ordenados.some((c) => c.subLabel.length > 0);
  return ordenados.map(({ item, subLabel }, idx) => {
    const base = stripComicExtension(item.name);
    return {
      drive_file_id: item.id,
      numero: temSubpastas ? idx + 1 : parseChapterNumber(item.name, idx + 1),
      titulo: subLabel ? `${subLabel} • ${base}` : base,
      tamanho_bytes: item.size ? Number(item.size) : null,
      aguarda: aguardaConversao(item),
    };
  });
}

/** Lê a saga, ou null se não abriu ou se só tem arquivos à espera. */
async function lerSaga(
  acervo: Acervo,
  pasta: DriveItem,
  personagemKey: string,
  capas: string[],
  titulo: string,
): Promise<SagaNoDrive | null> {
  const conteudo = await listComicFilesRecursive(acervo, pasta.id);
  if (!conteudo) return null;
  const { items, comics, completo } = conteudo;
  if (soAguardando(comics.map((c) => c.item))) return null;
  let capa: string | null = null;
  for (const prefixo of capas) capa ??= findImageId(items, prefixo);
  return {
    personagemKey,
    drive_folder_id: pasta.id,
    titulo,
    capa_drive_id: capa,
    ordem_leitura: parseChapterNumber(pasta.name, 1),
    capitulos: emCapitulos(comics),
    completo,
  };
}

/** Mangás: a própria editora faz o papel de personagem e cada pasta é uma saga. */
async function lerMangas(
  acervo: Acervo,
  editora: DriveItem,
  logoId: string | null,
  pastas: DriveItem[],
): Promise<EditoraNoDrive> {
  const sagas: SagaNoDrive[] = [];
  await emParalelo(pastas, PASTAS_JUNTAS, async (pasta) => {
    const saga = await lerSaga(
      acervo,
      pasta,
      editora.id,
      ['capa.', 'icone.'],
      pasta.name,
    );
    if (saga) sagas.push(saga);
  });
  return {
    personagens: [{
      drive_folder_id: editora.id,
      nome: editora.name,
      icone_drive_id: logoId,
      sagasAtivas: pastas.map((p) => p.id),
    }],
    personagensAtivos: [editora.id],
    sagas,
  };
}

async function lerHqs(
  acervo: Acervo,
  editora: DriveItem,
  itensDaEditora: DriveItem[],
  logoId: string | null,
  pastas: DriveItem[],
): Promise<EditoraNoDrive> {
  const personagens: PersonagemNoDrive[] = [];
  const sagas: SagaNoDrive[] = [];
  const pastasDeSaga: { pasta: DriveItem; personagem: DriveItem }[] = [];

  const lerPersonagem = (
    pasta: DriveItem,
    items: DriveItem[],
    icone: string | null,
  ) => {
    const incompleta = acervo.estaIncompleta(pasta.id);
    const nome = nomeDoPersonagem(pasta.name);
    const soltos = items.filter(isComicFile);
    const subpastas = items.filter((i) => i.mimeType === FOLDER_MIME);

    if (soltos.length > 0 && !soAguardando(soltos)) {
      sagas.push({
        personagemKey: pasta.id,
        drive_folder_id: pasta.id,
        titulo: nome,
        capa_drive_id: icone,
        capitulos: emCapitulos(
          soltos.map((item) => ({ item, relativePath: item.name, subLabel: '' })),
        ),
        completo: !incompleta,
      });
    }
    for (const sub of subpastas) {
      pastasDeSaga.push({ pasta: sub, personagem: pasta });
    }
    personagens.push({
      drive_folder_id: pasta.id,
      nome,
      icone_drive_id: icone,
      sagasAtivas: [
        ...subpastas.map((s) => s.id),
        ...(soltos.length > 0 || incompleta ? [pasta.id] : []),
      ],
    });
  };

  // Edições soltas na editora (ex.: The Boys) formam uma saga com o nome dela.
  const soltosDaEditora = itensDaEditora.filter(isComicFile);
  const editoraFazPersonagem = soltosDaEditora.length > 0 ||
    acervo.estaIncompleta(editora.id);
  if (soltosDaEditora.length > 0) {
    lerPersonagem(editora, soltosDaEditora, logoId);
  }
  await emParalelo(pastas, PASTAS_JUNTAS, async (pasta) => {
    const items = await acervo.listar(pasta.id);
    if (items) lerPersonagem(pasta, items, findImageId(items, 'icone.'));
  });

  await emParalelo(pastasDeSaga, PASTAS_JUNTAS, async (s) => {
    const saga = await lerSaga(
      acervo,
      s.pasta,
      s.personagem.id,
      ['capa.'],
      nomeDaSaga(s.pasta.name, s.personagem.name),
    );
    if (saga) sagas.push(saga);
  });
  return {
    personagens,
    personagensAtivos: [
      ...pastas.map((p) => p.id),
      ...(editoraFazPersonagem ? [editora.id] : []),
    ],
    sagas,
  };
}

// deno-lint-ignore no-explicit-any
type Linha = Record<string, any>;

/** Linhas de `tabela` cujos pais estão em `pais`, sem parar nas 1000 primeiras. */
async function carregar(
  adminClient: Linha,
  tabela: string,
  colunas: string,
  colunaPai: string,
  pais: string[],
): Promise<Linha[]> {
  const linhas: Linha[] = [];
  const grupos: string[][] = [];
  for (let i = 0; i < pais.length; i += PAIS_POR_CONSULTA) {
    grupos.push(pais.slice(i, i + PAIS_POR_CONSULTA));
  }
  await emParalelo(grupos, CONSULTAS_JUNTAS, async (grupo) => {
    for (let de = 0; ; de += LINHAS) {
      const { data, error } = await adminClient
        .from(tabela)
        .select(colunas)
        .in(colunaPai, grupo)
        .order('id')
        .range(de, de + LINHAS - 1);
      if (error) throw error;
      linhas.push(...data);
      if (data.length < LINHAS) break;
    }
  });
  return linhas;
}

/**
 * Grava só as linhas novas ou diferentes das que já estão no banco e devolve o
 * id de cada uma pela chave do Drive.
 */
async function gravar(
  adminClient: Linha,
  tabela: string,
  chave: string,
  existentes: Linha[],
  desejadas: Linha[],
): Promise<Map<string, string>> {
  const atuais = new Map(existentes.map((l) => [l[chave], l]));
  const ids = new Map<string, string>(existentes.map((l) => [l[chave], l.id]));
  const vistas = new Set<string>();
  const mudaram = desejadas.filter((nova) => {
    if (vistas.has(nova[chave])) return false;
    vistas.add(nova[chave]);
    const atual = atuais.get(nova[chave]);
    return !atual || Object.keys(nova).some((k) => atual[k] !== nova[k]);
  });
  for (let i = 0; i < mudaram.length; i += LINHAS) {
    const { data, error } = await adminClient
      .from(tabela)
      .upsert(mudaram.slice(i, i + LINHAS), { onConflict: chave })
      .select(`id, ${chave}`);
    if (error) throw error;
    for (const l of data) ids.set(l[chave], l.id);
  }
  return ids;
}

/**
 * Remove as linhas indicadas, desde que continuem no mesmo pai: outra parte da
 * varredura pode ter acabado de mudá-las de lugar.
 */
async function remover(
  adminClient: Linha,
  tabela: string,
  colunaPai: string,
  linhas: Linha[],
): Promise<number> {
  const porPai = new Map<string, string[]>();
  for (const l of linhas) {
    porPai.set(l[colunaPai], [...(porPai.get(l[colunaPai]) ?? []), l.id]);
  }
  for (const [pai, ids] of porPai) {
    for (let i = 0; i < ids.length; i += PAIS_POR_CONSULTA) {
      const { error } = await adminClient
        .from(tabela)
        .delete()
        .eq(colunaPai, pai)
        .in('id', ids.slice(i, i + PAIS_POR_CONSULTA));
      if (error) throw error;
    }
  }
  return linhas.length;
}

/**
 * Varre uma editora: lê tudo do Drive, compara com o banco e grava só as
 * diferenças. Se a leitura falhar no meio, nada é gravado nem removido.
 */
export async function varrerEditora(
  // deno-lint-ignore no-explicit-any
  adminClient: any,
  acervo: Acervo,
  pastaEditora: DriveItem,
): Promise<Contagem> {
  const counts = contagemZerada();
  const itens = await acervo.listar(pastaEditora.id);
  // Atalho sem acesso: mantém no catálogo o que já existia.
  if (!itens) return counts;
  const logoId = findImageId(itens, 'logo.');

  const { data: editora, error: edErr } = await adminClient
    .from('editoras')
    .upsert(
      {
        drive_folder_id: pastaEditora.id,
        nome: pastaEditora.name,
        logo_drive_id: logoId,
      },
      { onConflict: 'drive_folder_id' },
    )
    .select('id, tipo')
    .single();
  if (edErr) throw edErr;

  const manga = editora.tipo === 'manga' || /mang[aá]/i.test(pastaEditora.name);
  if (manga && editora.tipo !== 'manga') {
    await adminClient
      .from('editoras')
      .update({ tipo: 'manga' })
      .eq('id', editora.id);
  }

  const pastas = itens.filter((i) => i.mimeType === FOLDER_MIME);
  const drive = manga
    ? await lerMangas(acervo, pastaEditora, logoId, pastas)
    : await lerHqs(acervo, pastaEditora, itens, logoId, pastas);

  // Personagens
  const personagensAntes = await carregar(
    adminClient,
    'personagens',
    'id, editora_id, drive_folder_id, nome, icone_drive_id',
    'editora_id',
    [editora.id],
  );
  const personagemIds = await gravar(
    adminClient,
    'personagens',
    'drive_folder_id',
    personagensAntes,
    drive.personagens.map((p) => ({
      editora_id: editora.id,
      drive_folder_id: p.drive_folder_id,
      nome: p.nome,
      icone_drive_id: p.icone_drive_id,
    })),
  );

  // Sagas
  const sagasAntes = await carregar(
    adminClient,
    'sagas',
    'id, personagem_id, drive_folder_id, titulo, capa_drive_id, ordem_leitura',
    'personagem_id',
    drive.personagens.map((p) => personagemIds.get(p.drive_folder_id)!),
  );
  const linhasDeSaga = drive.sagas.map((s) => ({
    personagem_id: personagemIds.get(s.personagemKey)!,
    drive_folder_id: s.drive_folder_id,
    titulo: s.titulo,
    capa_drive_id: s.capa_drive_id,
    ...(s.ordem_leitura === undefined ? {} : { ordem_leitura: s.ordem_leitura }),
  }));
  // Em lotes separados: num lote só, a ordem ausente seria gravada como nula.
  const sagaIds = new Map<string, string>();
  for (const comOrdem of [true, false]) {
    const ids = await gravar(
      adminClient,
      'sagas',
      'drive_folder_id',
      sagasAntes,
      linhasDeSaga.filter((l) => 'ordem_leitura' in l === comOrdem),
    );
    for (const [chave, id] of ids) sagaIds.set(chave, id);
  }

  // Capítulos
  const capitulosAntes = await carregar(
    adminClient,
    'capitulos',
    'id, saga_id, drive_file_id, numero, titulo, tamanho_bytes',
    'saga_id',
    drive.sagas.map((s) => sagaIds.get(s.drive_folder_id)!),
  );
  const linhasDeCapitulo = drive.sagas.flatMap((s) =>
    s.capitulos.filter((c) => !c.aguarda).map(({ aguarda: _, ...c }) => ({
      saga_id: sagaIds.get(s.drive_folder_id)!,
      ...c,
    }))
  );
  await gravar(
    adminClient,
    'capitulos',
    'drive_file_id',
    capitulosAntes,
    linhasDeCapitulo,
  );

  counts.editoras = 1;
  counts.personagens = drive.personagens.length;
  counts.sagas = drive.sagas.length;
  counts.capitulos = linhasDeCapitulo.length;

  // Remoções por último, quando tudo o que mudou de lugar já foi gravado.
  const arquivos = new Set(
    drive.sagas.flatMap((s) => s.capitulos.map((c) => c.drive_file_id)),
  );
  const sagasCompletas = new Set(
    drive.sagas.filter((s) => s.completo)
      .map((s) => sagaIds.get(s.drive_folder_id)!),
  );
  counts.removidos += await remover(
    adminClient,
    'capitulos',
    'saga_id',
    capitulosAntes.filter((c) =>
      sagasCompletas.has(c.saga_id) && !arquivos.has(c.drive_file_id)
    ),
  );
  const sagasAtivas = new Set(drive.personagens.flatMap((p) => p.sagasAtivas));
  counts.removidos += await remover(
    adminClient,
    'sagas',
    'personagem_id',
    sagasAntes.filter((s) => !sagasAtivas.has(s.drive_folder_id)),
  );
  const personagensAtivos = new Set(drive.personagensAtivos);
  counts.removidos += await remover(
    adminClient,
    'personagens',
    'editora_id',
    personagensAntes.filter((p) => !personagensAtivos.has(p.drive_folder_id)),
  );
  return counts;
}
