import { type EmailDaFila, montarEmail } from './emails.ts';

const base: EmailDaFila = {
  tipo: 'aceito',
  nome: 'Ana',
  codigo: null,
  motivo: null,
  ate: null,
};

function contem(texto: string, parte: string, sim = true) {
  if (texto.includes(parte) !== sim) {
    throw new Error(`${sim ? 'faltou' : 'sobrou'} "${parte}" em:\n${texto}`);
  }
}

Deno.test('confirmação leva o código e não repete o nome digitado', () => {
  const m = montarEmail({ ...base, tipo: 'confirmacao', codigo: 'abc-1' });
  contem(m.html, 'href="https://alexandriaaa.netlify.app/?confirmar=abc-1"');
  contem(m.texto, '/?confirmar=abc-1');
  contem(m.html, 'Ana', false);
});

Deno.test('o que a pessoa escreveu não vira HTML', () => {
  const m = montarEmail({
    ...base,
    tipo: 'banimento',
    nome: '<img src=x>',
    motivo: 'a & "b" <a href="x">',
  });
  contem(m.html, '<img src=x>', false);
  contem(m.html, '<a href="x">', false);
  contem(m.texto, 'Motivo: a & "b" <a href="x">');
});

Deno.test('banimento diz o prazo no horário de Brasília', () => {
  const m = montarEmail({
    ...base,
    tipo: 'banimento',
    ate: '2027-01-10T01:30:00Z',
  });
  contem(m.texto, '9 de janeiro de 2027, às 22:30 (horário de Brasília)');
  contem(m.texto, 'Motivo', false);
  const sempre = montarEmail({ ...base, tipo: 'banimento' });
  contem(sempre.texto, 'permanente');
});
