"""Gera miniaturas das capas do catálogo e guarda no bucket `capas` do Supabase.

Sem elas, cada capa mostrada no app abre o arquivo da HQ no Drive e baixa a
primeira página inteira. Roda no GitHub Actions após o `drive-scan` e só gera o
que ainda falta. Do Drive, só lê.
"""

from __future__ import annotations

import argparse
import io
import json
import os
import re
import sys
import threading
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

import pypdfium2 as pdfium
import requests
from google.auth.transport.requests import Request
from google.oauth2 import service_account
from PIL import Image, ImageOps, UnidentifiedImageError

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from sync_comicinfo import DRIVE_SCOPES, _normalize_secret  # noqa: E402

BUCKET = "capas"
LARGURA = 360
QUALIDADE = 70
CACHE_SEGUNDOS = 30 * 24 * 3600
IMAGE_EXTS = (".jpg", ".jpeg", ".png", ".webp", ".gif")
DRIVE_FILES = "https://www.googleapis.com/drive/v3/files"
PAGINA = 1000
FINAL_DO_ZIP = 128 * 1024
TRECHO_DO_PDF = 1024 * 1024
MAX_IMAGEM = 60 * 1024 * 1024
# O arquivo é que está com problema: repetir sem trocá-lo não adianta.
ERROS_DO_ARQUIVO = (
    zipfile.BadZipFile,
    UnidentifiedImageError,
    pdfium.PdfiumError,
    ValueError,
)

_local = threading.local()
# O PDFium não aceita uso por várias threads ao mesmo tempo.
_trava_pdf = threading.Lock()


def _sessao() -> requests.Session:
    if not hasattr(_local, "sessao"):
        _local.sessao = requests.Session()
    return _local.sessao


def pedir(metodo: str, url: str, **kwargs) -> requests.Response:
    """Faz o pedido, tentando de novo em falhas passageiras."""
    kwargs.setdefault("timeout", 60)
    for tentativa in range(4):
        ultima = tentativa == 3
        try:
            resp = _sessao().request(metodo, url, **kwargs)
        except (requests.ConnectionError, requests.Timeout):
            if ultima:
                raise
        else:
            # No Drive, 403 também significa "pedidos demais".
            excesso = resp.status_code == 429 or (
                resp.status_code == 403 and re.search("ratelimit|quota", resp.text, re.I)
            )
            if ultima or not (excesso or resp.status_code >= 500):
                resp.raise_for_status()
                return resp
        time.sleep(2**tentativa)
    raise AssertionError("inalcançável")


class Drive:
    def __init__(self, token: str) -> None:
        self._headers = {"Authorization": f"Bearer {token}"}

    def metadados(self, file_id: str) -> dict:
        return pedir(
            "GET",
            f"{DRIVE_FILES}/{file_id}",
            params={"fields": "size,mimeType,thumbnailLink", "supportsAllDrives": "true"},
            headers=self._headers,
        ).json()

    def trecho(self, file_id: str, inicio: int, fim: int) -> bytes:
        """Bytes [inicio, fim) do arquivo."""
        resp = pedir(
            "GET",
            f"{DRIVE_FILES}/{file_id}",
            params={"alt": "media", "supportsAllDrives": "true"},
            headers={**self._headers, "Range": f"bytes={inicio}-{fim - 1}"},
        )
        return resp.content

    def miniatura(self, link: str) -> bytes:
        link = re.sub(r"=s\d+$", "=s640", link)
        return pedir("GET", link, headers=self._headers).content


class ArquivoRemoto(io.RawIOBase):
    """Arquivo do Drive lido aos pedaços, para não baixar a HQ toda."""

    def __init__(self, drive: Drive, file_id: str, tamanho: int) -> None:
        self._drive = drive
        self._id = file_id
        self._tamanho = tamanho
        self._pos = 0
        self._inicio = 0
        self._bloco = b""
        self.carregar(tamanho - FINAL_DO_ZIP, tamanho)

    def carregar(self, inicio: int, fim: int) -> None:
        inicio, fim = max(0, inicio), min(self._tamanho, fim)
        self._bloco = self._drive.trecho(self._id, inicio, fim)
        if len(self._bloco) != fim - inicio:
            raise OSError("trecho incompleto")
        self._inicio = inicio

    def readable(self) -> bool:
        return True

    def seekable(self) -> bool:
        return True

    def tell(self) -> int:
        return self._pos

    def seek(self, deslocamento: int, origem: int = io.SEEK_SET) -> int:
        base = {io.SEEK_SET: 0, io.SEEK_CUR: self._pos, io.SEEK_END: self._tamanho}
        self._pos = max(0, base[origem] + deslocamento)
        return self._pos

    def readinto(self, destino) -> int:
        n = min(len(destino), self._tamanho - self._pos)
        if n <= 0:
            return 0
        fim = self._pos + n
        if self._pos < self._inicio or fim > self._inicio + len(self._bloco):
            self.carregar(self._pos, max(fim, self._pos + FINAL_DO_ZIP))
        de = self._pos - self._inicio
        destino[:n] = self._bloco[de : de + n]
        self._pos = fim
        return n


class PdfRemoto(ArquivoRemoto):
    """Guarda tudo o que já baixou: o PDFium vai e volta pelo arquivo."""

    def carregar(self, inicio: int, fim: int) -> None:
        if not hasattr(self, "_blocos"):
            self._blocos: dict[int, bytes] = {}
        t = TRECHO_DO_PDF
        primeiro = max(0, inicio) // t
        ultimo = (min(self._tamanho, fim) - 1) // t
        for i in range(primeiro, ultimo + 1):
            if i not in self._blocos:
                de, ate = i * t, min(self._tamanho, (i + 1) * t)
                self._blocos[i] = self._drive.trecho(self._id, de, ate)
                if len(self._blocos[i]) != ate - de:
                    raise OSError("trecho incompleto")
        self._bloco = b"".join(self._blocos[i] for i in range(primeiro, ultimo + 1))
        self._inicio = primeiro * t


def _ordem_natural(nome: str) -> list:
    return [
        (0, int(p), "") if p.isdecimal() else (1, 0, p)
        for p in re.split(r"(\d+)", nome.lower())
        if p
    ]


def primeira_pagina(arquivo: ArquivoRemoto) -> bytes:
    with zipfile.ZipFile(arquivo) as zf:
        paginas = [
            i
            for i in zf.infolist()
            if i.filename.lower().endswith(IMAGE_EXTS)
            and "__macosx" not in i.filename.lower()
            and not i.filename.rsplit("/", 1)[-1].startswith("._")
            and 0 < i.file_size <= MAX_IMAGEM
        ]
        if not paginas:
            raise ValueError("nenhuma página encontrada")
        capa = min(paginas, key=lambda i: _ordem_natural(i.filename))
        # Traz a página inteira de uma vez; a folga cobre o cabeçalho local.
        arquivo.carregar(
            capa.header_offset, capa.header_offset + capa.compress_size + 4096
        )
        return zf.read(capa)


def reduzir(dados: bytes) -> bytes:
    with Image.open(io.BytesIO(dados)) as original:
        # No JPEG, decodifica já reduzido: bem mais rápido.
        original.draft("RGB", (LARGURA * 2, LARGURA * 2))
        img = ImageOps.exif_transpose(original)
        transparente = "A" in img.getbands() or "transparency" in img.info
        img = img.convert("RGBA" if transparente else "RGB")
    # Tiras muito altas (webtoon) aparecem no app pelo meio: guarda só ele.
    largura, altura = img.size
    if altura > largura * 2:
        topo = (altura - largura * 2) // 2
        img = img.crop((0, topo, largura, topo + largura * 2))
    img.thumbnail((LARGURA, LARGURA * 2), Image.Resampling.LANCZOS)
    saida = io.BytesIO()
    img.save(saida, "WEBP", quality=QUALIDADE, method=4)
    return saida.getvalue()


def primeira_pagina_pdf(arquivo: ArquivoRemoto) -> bytes:
    pdf = pdfium.PdfDocument(arquivo)
    try:
        pagina = pdf[0]
        escala = LARGURA * 2 / pagina.get_width()
        saida = io.BytesIO()
        pagina.render(scale=escala).to_pil().convert("RGB").save(saida, "PNG")
        return saida.getvalue()
    finally:
        pdf.close()


def capa_de_capitulo(drive: Drive, file_id: str, tamanho: int | None) -> bytes:
    meta = None
    if not tamanho:
        meta = drive.metadados(file_id)
        tamanho = int(meta.get("size") or 0)
    try:
        return reduzir(primeira_pagina(ArquivoRemoto(drive, file_id, tamanho)))
    except Exception:
        # PDF ou ZIP fora do padrão: usa a prévia do próprio Drive, se houver.
        meta = meta or drive.metadados(file_id)
        if link := meta.get("thumbnailLink"):
            return reduzir(drive.miniatura(link))
        if meta.get("mimeType") != "application/pdf":
            raise
    with _trava_pdf:
        pagina = primeira_pagina_pdf(PdfRemoto(drive, file_id, tamanho))
    return reduzir(pagina)


def capa_de_imagem(drive: Drive, file_id: str) -> bytes:
    tamanho = int(drive.metadados(file_id).get("size") or 0)
    if not 0 < tamanho <= MAX_IMAGEM:
        raise ValueError(f"tamanho fora do esperado: {tamanho}")
    return reduzir(drive.trecho(file_id, 0, tamanho))


def marca(file_id: str, tamanho: int | None) -> str:
    """Nome que registra que o arquivo não deu capa.

    Leva o tamanho: se o arquivo for trocado, a marca deixa de valer.
    """
    return f"{file_id}.falhou-{tamanho or 0}"


class Supabase:
    def __init__(self, url: str, chave: str) -> None:
        self._url = url.rstrip("/")
        self._headers = {"apikey": chave, "User-Agent": "AlexandriaCapas/1.0"}
        if chave.startswith("eyJ"):
            self._headers["Authorization"] = f"Bearer {chave}"

    def linhas(self, tabela: str, colunas: str) -> list[dict]:
        todas: list[dict] = []
        while True:
            lote = pedir(
                "GET",
                f"{self._url}/rest/v1/{tabela}",
                params={
                    "select": colunas,
                    "order": "id",
                    "limit": PAGINA,
                    "offset": len(todas),
                },
                headers=self._headers,
            ).json()
            todas += lote
            if len(lote) < PAGINA:
                return todas

    def capas(self) -> dict[str, int]:
        """Tamanho em bytes de cada objeto do bucket, pelo nome sem `.webp`.

        Além das miniaturas, há as marcas de arquivos sem capa (ver `marca`).
        """
        prontas: dict[str, int] = {}
        inicio = 0
        while True:
            lote = pedir(
                "POST",
                f"{self._url}/storage/v1/object/list/{BUCKET}",
                json={
                    "prefix": "",
                    "limit": PAGINA,
                    "offset": inicio,
                    "sortBy": {"column": "name", "order": "asc"},
                },
                headers=self._headers,
            ).json()
            for obj in lote:
                tamanho = int((obj.get("metadata") or {}).get("size") or 0)
                prontas[obj["name"].removesuffix(".webp")] = tamanho
            inicio += len(lote)
            if len(lote) < PAGINA:
                return prontas

    def enviar(self, file_id: str, dados: bytes) -> None:
        pedir(
            "POST",
            f"{self._url}/storage/v1/object/{BUCKET}/{file_id}.webp",
            data=dados,
            headers={
                **self._headers,
                "Content-Type": "image/webp",
                "Cache-Control": f"max-age={CACHE_SEGUNDOS}",
                "x-upsert": "true",
            },
        )

    def apagar(self, ids: list[str]) -> None:
        for i in range(0, len(ids), 500):
            pedir(
                "DELETE",
                f"{self._url}/storage/v1/object/{BUCKET}",
                json={"prefixes": [f"{x}.webp" for x in ids[i : i + 500]]},
                headers=self._headers,
            )


def capas_do_catalogo(supa: Supabase) -> dict[str, tuple[bool, int | None]]:
    """Capas que o app mostra, das mais vistas para as menos vistas.

    O valor diz se é um capítulo (e não uma imagem solta) e o tamanho do arquivo.
    """
    querem: dict[str, tuple[bool, int | None]] = {}
    for tabela, coluna in (
        ("sagas", "capa_drive_id"),
        ("personagens", "icone_drive_id"),
        ("editoras", "logo_drive_id"),
    ):
        for linha in supa.linhas(tabela, f"id,{coluna}"):
            if linha[coluna]:
                querem.setdefault(linha[coluna], (False, None))

    capitulos = supa.linhas("capitulos", "id,saga_id,numero,drive_file_id,tamanho_bytes")
    capitulos.sort(key=lambda c: c["numero"] or 0)
    # Primeiro o capítulo que representa cada saga, depois todos os outros.
    sagas_vistas: set[str] = set()
    primeiros, outros = [], []
    for c in capitulos:
        (outros if c["saga_id"] in sagas_vistas else primeiros).append(c)
        sagas_vistas.add(c["saga_id"])
    for c in primeiros + outros:
        if c["drive_file_id"]:
            querem.setdefault(c["drive_file_id"], (True, c["tamanho_bytes"]))
    return querem


def main() -> int:
    parser = argparse.ArgumentParser(description="Gera miniaturas das capas do catálogo.")
    parser.add_argument("--skip-if-unconfigured", action="store_true")
    parser.add_argument("--paralelo", type=int, default=16)
    # Abaixo de 1 h, a validade do token do Google.
    parser.add_argument("--max-minutos", type=float, default=45)
    # O plano grátis do Supabase guarda 1 GB, somando as fotos de perfil.
    parser.add_argument("--max-mb", type=int, default=850)
    args = parser.parse_args()

    sa_raw = os.environ.get("GOOGLE_SERVICE_ACCOUNT_JSON", "").strip()
    url = _normalize_secret(os.environ.get("SUPABASE_URL", ""), "SUPABASE_URL")
    chave = _normalize_secret(
        os.environ.get("SUPABASE_SERVICE_ROLE_KEY", ""), "SUPABASE_SERVICE_ROLE_KEY"
    )
    if not sa_raw or not url or not chave:
        print("[AVISO] Secrets do Supabase/Drive não configurados; capas puladas.")
        return 0 if args.skip_if_unconfigured else 1

    supa = Supabase(url, chave)
    querem = capas_do_catalogo(supa)
    if not querem:
        print("[AVISO] Catálogo vazio; nada foi gerado nem apagado.")
        return 0
    prontas = supa.capas()

    marcas = {marca(x, tamanho) for x, (_, tamanho) in querem.items()}
    sobrando = [x for x in prontas if x not in querem and x not in marcas]
    supa.apagar(sobrando)
    guardado = sum(prontas.values()) - sum(prontas[x] for x in sobrando)
    faltam = [
        x
        for x, (_, tamanho) in querem.items()
        if x not in prontas and marca(x, tamanho) not in prontas
    ]
    sem_capa = sum(m in prontas for m in marcas)
    print(
        f"Capas: {len(querem)} no catálogo, {len(faltam)} a gerar, "
        f"{sem_capa} sem capa possível, {len(sobrando)} apagadas."
    )
    if not faltam:
        return 0

    creds = service_account.Credentials.from_service_account_info(
        json.loads(sa_raw), scopes=DRIVE_SCOPES
    )
    creds.refresh(Request())
    drive = Drive(creds.token)
    prazo = time.monotonic() + args.max_minutos * 60
    limite = args.max_mb * 1024 * 1024
    trava = threading.Lock()

    def gerar(file_id: str) -> bool:
        """Falso se o prazo ou o espaço acabou antes desta capa."""
        nonlocal guardado
        if time.monotonic() > prazo or guardado >= limite:
            return False
        capitulo, tamanho = querem[file_id]
        dados = (
            capa_de_capitulo(drive, file_id, tamanho)
            if capitulo
            else capa_de_imagem(drive, file_id)
        )
        supa.enviar(file_id, dados)
        with trava:
            guardado += len(dados)
        return True

    geradas = falhas = passageiras = adiadas = 0
    with ThreadPoolExecutor(args.paralelo) as pool:
        tarefas = {pool.submit(gerar, x): x for x in faltam}
        for tarefa in as_completed(tarefas):
            try:
                if tarefa.result():
                    geradas += 1
                    if geradas % 1000 == 0:
                        print(f"{geradas} geradas...", flush=True)
                else:
                    adiadas += 1
            except Exception as exc:  # noqa: BLE001 - uma capa ruim não para as outras
                falhas += 1
                file_id = tarefas[tarefa]
                status = getattr(getattr(exc, "response", None), "status_code", "")
                print(f"[FALHA] {file_id}: {type(exc).__name__} {status}")
                if isinstance(exc, ERROS_DO_ARQUIVO) and not isinstance(
                    exc, requests.RequestException
                ):
                    supa.enviar(marca(file_id, querem[file_id][1]), b"-")
                else:
                    passageiras += 1

    print(
        f"{geradas} geradas, {falhas} falhas, {adiadas} para a próxima vez; "
        f"{guardado / 1024 / 1024:.0f} MB guardados."
    )
    if guardado >= limite:
        print(f"[AVISO] Limite de {args.max_mb} MB atingido.")
    # Nada deu certo em um lote grande: o problema não são os arquivos.
    return 1 if geradas == 0 and passageiras > 20 else 0


if __name__ == "__main__":
    raise SystemExit(main())
