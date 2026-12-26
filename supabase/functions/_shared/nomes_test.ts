import { nomeDaSaga } from './nomes.ts';

Deno.test('nome da saga a partir da pasta', () => {
  const casos: [string, string, string][] = [
    ['2016', 'Viúva Negra', 'Viúva Negra (2016)'],
    ['2014', 'She Hulk', 'Mulher-Hulk (2014)'],
    ['Volume 01', 'Hawkeye', 'Gavião Arqueiro, volume 1'],
    ['2099', 'Homem-Aranha', 'Homem-Aranha 2099'],
    ['Volume 05', 'Nova', 'Nova, volume 5'],
    ['VOL. 01 (1-4)', 'Invencivel', 'Invencível, volume 1 (edições 1 a 4)'],
    ['16 - Batman_ Morte em Família', 'Batman', 'Batman: Morte em Família'],
    [
      '38 - Batman_ A Ressureição de Ra_s Al Ghul',
      'Batman',
      "Batman: A Ressurreição de Ra's al Ghul",
    ],
    ['02. Pós-Crise', 'Jason Todd', 'Jason Todd: Pós-Crise'],
    ['Noir (2009)', 'Wolverine', 'Wolverine: Noir (2009)'],
    ['Homem-Aranha (2019)', 'Homem-Aranha', 'Homem-Aranha (2019)'],
    ['Homem-Aranha (2019)', 'Miles Morales', 'Miles Morales: Homem-Aranha (2019)'],
    ['(1984) Guerras Secretas', 'Sagas', 'Guerras Secretas (1984)'],
    ['A Canção da Fênix  Eco', 'Sagas', 'A Canção da Fênix: Eco'],
    // Já estão bons: ficam como a pasta.
    ['Planeta Hulk (2006)', 'Hulk', 'Planeta Hulk (2006)'],
    ['Marvel 1602', 'Sagas', 'Marvel 1602'],
  ];
  for (const [pasta, personagem, esperado] of casos) {
    const veio = nomeDaSaga(pasta, personagem);
    if (veio !== esperado) throw new Error(`esperado ${esperado}, veio ${veio}`);
  }
});
