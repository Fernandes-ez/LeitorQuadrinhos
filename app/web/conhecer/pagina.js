// Link direto do APK mais recente; sem resposta, fica a página da versão.
fetch('https://api.github.com/repos/Fernandes-ez/LeitorQuadrinhos/releases/latest')
  .then((r) => r.json())
  .then(({ assets = [] }) => {
    const apk = assets.find((a) => a.name.endsWith('.apk'));
    if (apk) document.querySelectorAll('[data-apk]').forEach((a) => (a.href = apk.browser_download_url));
  })
  .catch(() => {});

// O balão acompanha o que a pessoa escreve e vira a mensagem.
const campo = document.querySelector('#gibi');
const nome = document.querySelector('#balao-nome');
const retorno = document.querySelector('#retorno');
const padrao = nome.textContent;
campo.addEventListener('input', () => {
  nome.textContent = campo.value.trim() || padrao;
  retorno.textContent = '';
});
document.querySelector('#indica-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const gibi = campo.value.trim();
  if (!gibi) {
    retorno.textContent = 'Escreva o nome primeiro.';
    campo.focus();
    return;
  }
  const url = location.href.split(/[?#]/)[0];
  const text = `Acho que você vai gostar de ${gibi}. Depois me conta o que achou.`;
  if (navigator.share) {
    try {
      await navigator.share({ text, url });
      retorno.textContent = 'Enviado.';
    } catch (erro) {
      if (erro.name !== 'AbortError') retorno.textContent = 'Não deu certo. Tente de novo.';
    }
  } else {
    window.open(`https://wa.me/?text=${encodeURIComponent(`${text} ${url}`)}`, '_blank', 'noopener');
  }
});
