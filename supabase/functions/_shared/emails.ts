export const SITE = 'https://alexandriaaa.netlify.app';

export interface EmailDaFila {
  tipo:
    | 'confirmacao'
    | 'aceito'
    | 'recusado'
    | 'banimento'
    | 'desbanimento';
  nome: string;
  codigo: string | null;
  motivo: string | null;
  ate: string | null;
}

interface Conteudo {
  assunto: string;
  titulo: string;
  paragrafos: string[];
  botao?: { texto: string; link: string };
  rodape: string;
}

function dataPorExtenso(iso: string): string {
  const d = new Date(iso);
  const fuso = { timeZone: 'America/Sao_Paulo' } as const;
  const dia = d.toLocaleDateString('pt-BR', { ...fuso, dateStyle: 'long' });
  const hora = d.toLocaleTimeString('pt-BR', { ...fuso, timeStyle: 'short' });
  return `${dia}, às ${hora} (horário de Brasília)`;
}

function conteudo(e: EmailDaFila): Conteudo {
  switch (e.tipo) {
    case 'confirmacao':
      // Sem o nome: quem recebe pode não ser quem preencheu o cadastro.
      return {
        assunto: 'Confirme seu e-mail no Alexandria',
        titulo: 'Confirme seu e-mail',
        paragrafos: [
          'Recebemos um pedido para entrar no clube com este endereço. ' +
          'Toque no botão para confirmar que ele é seu.',
          'É por aqui que você recebe a resposta do administrador e ' +
          'recupera a senha, se precisar.',
        ],
        botao: {
          texto: 'Confirmar meu e-mail',
          link: `${SITE}/?confirmar=${encodeURIComponent(e.codigo ?? '')}`,
        },
        rodape: 'Se não foi você que pediu, ignore este e-mail.',
      };
    case 'aceito':
      return {
        assunto: 'Seu cadastro no Alexandria foi aceito',
        titulo: `Boas-vindas ao clube, ${e.nome}`,
        paragrafos: [
          'O administrador aceitou seu cadastro. Entre com o e-mail e a ' +
          'senha que você escolheu e comece a ler.',
        ],
        botao: { texto: 'Entrar no Alexandria', link: SITE },
        rodape: 'No Android, o aplicativo está no mesmo endereço, em ' +
          '"Baixar para Android".',
      };
    case 'recusado':
      return {
        assunto: 'Resposta ao seu cadastro no Alexandria',
        titulo: 'Seu cadastro não foi aceito',
        paragrafos: [
          `Olá, ${e.nome}. O administrador do clube leu seu pedido e ` +
          'decidiu não aceitar desta vez.',
        ],
        rodape: 'Você recebeu este e-mail porque pediu para entrar no ' +
          'Alexandria Comics.',
      };
    case 'banimento':
      return {
        assunto: e.ate
          ? 'Seu acesso ao Alexandria foi suspenso'
          : 'Sua conta no Alexandria foi banida',
        titulo: e.ate ? 'Seu acesso foi suspenso' : 'Sua conta foi banida',
        paragrafos: [
          e.ate
            ? `Olá, ${e.nome}. O administrador suspendeu seu acesso ao ` +
              `clube. Você volta a entrar em ${dataPorExtenso(e.ate)}.`
            : `Olá, ${e.nome}. O administrador baniu sua conta do clube ` +
              'de forma permanente.',
          ...(e.motivo ? [`Motivo: ${e.motivo}`] : []),
        ],
        rodape: 'Você recebeu este e-mail porque tem uma conta no ' +
          'Alexandria Comics.',
      };
    case 'desbanimento':
      return {
        assunto: 'Seu acesso ao Alexandria voltou',
        titulo: 'Seu acesso voltou',
        paragrafos: [
          `Olá, ${e.nome}. O administrador cancelou seu banimento. Você já ` +
          'pode entrar de novo, com o mesmo e-mail e a mesma senha.',
        ],
        botao: { texto: 'Entrar no Alexandria', link: SITE },
        rodape: 'Você recebeu este e-mail porque tem uma conta no ' +
          'Alexandria Comics.',
      };
  }
}

function escapar(texto: string): string {
  return texto.replace(
    /[&<>"']/g,
    (c) => `&#${c.charCodeAt(0)};`,
  );
}

/// Monta o e-mail no visual do aplicativo, igual ao de senha nova, que fica no
/// painel do Supabase. Os leitores de e-mail só respeitam estilos na própria
/// tag e tabelas.
export function montarEmail(e: EmailDaFila) {
  const c = conteudo(e);
  const linha = (texto: string, estilo: string) =>
    `<tr><td style="${estilo}">${escapar(texto)}</td></tr>`;
  const corpo = c.paragrafos.map((p) =>
    linha(p, 'padding:0 0 16px;font-size:17px;line-height:26px;color:#F5F6FA;')
  ).join('\n');
  const botao = c.botao
    ? `<tr><td style="padding:8px 0 0;font-size:0;line-height:0;">&nbsp;</td></tr>
<tr><td align="center" bgcolor="#E62429" style="background-color:#E62429;border-radius:12px;">
<a href="${
      escapar(c.botao.link)
    }" style="display:block;padding:15px 24px;font-size:17px;line-height:22px;font-weight:700;color:#FFFFFF;text-decoration:none;">${
      escapar(c.botao.texto)
    }</a>
</td></tr>`
    : '';
  const html = `<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="dark">
<meta name="supported-color-schemes" content="dark">
<title>${escapar(c.assunto)}</title>
</head>
<body style="margin:0;padding:0;background-color:#070A10;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#070A10" style="background-color:#070A10;">
<tr><td align="center" style="padding:40px 24px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:440px;font-family:Barlow,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;">
<tr><td align="center" style="padding:0 0 32px;">
<img src="${SITE}/icons/email-cabecalho.png" width="280" height="140" alt="Alexandria Comics" style="display:block;border:0;font-size:32px;line-height:40px;font-weight:700;color:#F5F6FA;">
</td></tr>
${
    linha(
      c.titulo,
      "padding:0 0 10px;font-family:'Barlow Condensed','Roboto Condensed','Arial Narrow',Arial,sans-serif;font-size:28px;line-height:34px;font-weight:700;color:#F5F6FA;",
    )
  }
${corpo}
${botao}
${
    linha(
      c.rodape,
      'padding:24px 0 0;font-size:15px;line-height:23px;color:#A3AABD;',
    )
  }
</table>
</td></tr>
</table>
</body>
</html>`;
  const texto = [
    c.titulo,
    ...c.paragrafos,
    ...(c.botao ? [`${c.botao.texto}: ${c.botao.link}`] : []),
    c.rodape,
  ].join('\n\n');
  return { assunto: c.assunto, html, texto };
}
