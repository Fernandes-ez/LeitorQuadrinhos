/**
 * Nomes do catálogo a partir dos nomes das pastas no Drive. As pastas não são
 * renomeadas: o número na frente delas define a ordem de leitura.
 */

const PERSONAGENS: Record<string, string> = {
  'Cavaleiro Da Lua': 'Cavaleiro da Lua',
  'Hawkeye': 'Gavião Arqueiro',
  'Homem De Gelo': 'Homem de Gelo',
  'Senhor Das Estrelas': 'Senhor das Estrelas',
  'She Hulk': 'Mulher-Hulk',
  'Invencivel': 'Invencível',
};

/** Pastas cujo nome precisa de mais do que as regras gerais. */
const EXCECOES: Record<string, string> = {
  'ALIÁS - 2001': 'Jessica Jones: Aliás (2001)',
  'As Poderosas Valquíria': 'As Poderosas Valquírias',
  'Batman N52': 'Batman: Novos 52',
  'Batman: O Que Aconteceu ao Cavaleiro das Trevas':
    'Batman: O Que Aconteceu ao Cavaleiro das Trevas?',
  'Bruce Wayne - Assassino': 'Bruce Wayne: Assassino',
  'Bruce Wayne - Fugitivo': 'Bruce Wayne: Fugitivo',
  'O Dia que O Robin Morreu': 'O Dia em que Robin Morreu',
  'Rebirth Renascimento: Capuz Vermelho': 'Jason Todd: Renascimento',
};

const GRAFIA: [RegExp, string][] = [
  [/Ressureição/g, 'Ressurreição'],
  [/Ascenção/g, 'Ascensão'],
  [/Invisivel/g, 'Invisível'],
  [/Espiritos/g, 'Espíritos'],
  [/Intergalático/g, 'Intergaláctico'],
  [/Valquirías/g, 'Valquírias'],
  [/Ben Relly/g, 'Ben Reilly'],
  [/Cara à Cara/g, 'Cara a Cara'],
  [/Ra's Al Ghul/g, "Ra's al Ghul"],
  [/Homem - Aranha/g, 'Homem-Aranha'],
  [/Solitário Para/g, 'Solitário para'],
  [/Batman e O /g, 'Batman e o '],
  [/Batman e Os /g, 'Batman e os '],
  [/Morte e As /g, 'Morte e as '],
];

/** Nomes que se repetem entre personagens ou não dizem de quem são. */
const GENERICOS = new Set([
  'Capuz Vermelho',
  'Cósmico',
  'DC K.O.',
  'Depois de sua Morte',
  'Homem-Aranha',
  'Infinite Frontier',
  'Infinity Comics',
  'Marvel Knight',
  'Noir',
  'Novos 52',
  'Preto, Branco e Sangue',
  'Pré-Crise',
  'Pós-Crise',
  'Renascido',
  'Renascimento',
  'Ultimate',
  'Universos Alternativos',
  'Vingadores Origens',
]);

/** Pastas de personagem que só agrupam sagas de vários heróis. */
const AGRUPADORES = new Set(['Sagas']);

/** Linha em que as sagas têm o mesmo nome dos heróis de sempre. */
const LINHA_PROPRIA = 'DC Absolute';
const TITULOS_DA_LINHA = new Set([
  'All In One',
  'DC Tudo ou Nada',
  'Mal Absoluto',
]);

export function nomeDoPersonagem(pasta: string): string {
  const nome = pasta.normalize('NFC').trim();
  return PERSONAGENS[nome] ?? nome;
}

export function nomeDaSaga(pasta: string, pastaPersonagem: string): string {
  const personagem = nomeDoPersonagem(pastaPersonagem);
  let nome = pasta.normalize('NFC').trim();

  if (/^(19|20)\d\d$/.test(nome)) {
    // "2099" é o nome da série, não o ano em que saiu.
    return Number(nome) > 2050
      ? `${personagem} ${nome}`
      : `${personagem} (${nome})`;
  }
  const volume = nome.match(/^vol(?:ume)?\.?\s*(\d+)(?:\s*\((.+)\))?$/i);
  if (volume) {
    const edicoes = volume[2]?.replace('-', ' a ');
    return `${personagem}, volume ${Number(volume[1])}` +
      (edicoes ? ` (edições ${edicoes})` : '');
  }

  nome = nome
    .replace(/^\d{1,2}(?: - |\. )/, '')
    .replace(/_ /g, ': ')
    .replace(/_s\b/g, "'s")
    .replace(/ {2,}/g, ': ')
    .replace(/^\(((?:19|20)\d\d)\) (.+)$/, '$2 ($1)');
  for (const [errado, certo] of GRAFIA) nome = nome.replace(errado, certo);
  if (nome in EXCECOES) return EXCECOES[nome];

  const semAno = nome.replace(/ \((19|20)\d\d\)$/, '');
  const generico = GENERICOS.has(semAno) && semAno !== personagem &&
    !AGRUPADORES.has(personagem);
  const daLinha = personagem === LINHA_PROPRIA && !TITULOS_DA_LINHA.has(nome);
  return generico || daLinha ? `${personagem}: ${nome}` : nome;
}
