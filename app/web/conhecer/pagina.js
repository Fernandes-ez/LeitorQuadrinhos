// Link direto do APK mais recente; sem resposta, fica a página da versão.
fetch('https://api.github.com/repos/Fernandes-ez/LeitorQuadrinhos/releases/latest')
  .then((r) => r.json())
  .then(({ assets = [] }) => {
    const apk = assets.find((a) => a.name.endsWith('.apk'));
    if (apk) document.querySelectorAll('[data-apk]').forEach((a) => (a.href = apk.browser_download_url));
  })
  .catch(() => {});

// Passe adiante: o bilhete acompanha o que a pessoa escreve e vira mensagem.
const campo = document.querySelector('#gibi');
const nome = document.querySelector('#bilhete-nome');
const retorno = document.querySelector('#retorno');
const padrao = nome.textContent;
campo.addEventListener('input', () => {
  nome.textContent = campo.value.trim() || padrao;
  retorno.textContent = '';
});
document.querySelector('#passe-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const gibi = campo.value.trim();
  if (!gibi) {
    retorno.textContent = 'Escreva o nome de um quadrinho primeiro.';
    campo.focus();
    return;
  }
  const url = location.href.split(/[?#]/)[0];
  const text = `Se eu pudesse te emprestar um gibi hoje, seria “${gibi}”. E você, qual passaria adiante?`;
  if (navigator.share) {
    try {
      await navigator.share({ text, url });
      retorno.textContent = 'Passado adiante. Valeu!';
    } catch (erro) {
      if (erro.name !== 'AbortError') retorno.textContent = 'Não deu para compartilhar. Tente de novo.';
    }
  } else {
    window.open(`https://wa.me/?text=${encodeURIComponent(`${text} ${url}`)}`, '_blank', 'noopener');
  }
});

// Entrada de cada parte, uma vez só.
const partes = document.querySelectorAll(
  '.heroi-texto>*,.historia-abre>*,.memoria,.junto-texto>*,.junto .tela,.voto-texto>*,.janela,.leitor>h2,.leitor figure,.gratis>*,.passe-texto>*,.bilhete,.duvidas>h2,.perguntas details,.portas>h2,.porta',
);
const olho = new IntersectionObserver(
  (es) => es.forEach((e) => {
    if (!e.isIntersecting) return;
    e.target.classList.add('visto');
    olho.unobserve(e.target);
  }),
  { rootMargin: '0px 0px -8% 0px' },
);
partes.forEach((p) => {
  p.style.setProperty('--i', [...p.parentElement.children].indexOf(p) % 6);
  p.classList.add('entra');
  olho.observe(p);
});
