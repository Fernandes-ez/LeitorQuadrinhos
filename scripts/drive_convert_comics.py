"""Converte quadrinhos (.cbr, .rar, .cb7, .7z) diretamente no Google Drive para .cbz.

Pensado para rodar no GitHub Actions antes do `drive-scan`, mantendo o acervo
em .cbz sem perda de qualidade.

Variáveis de ambiente esperadas:
    GOOGLE_SERVICE_ACCOUNT_JSON  JSON da Service Account (ou caminho para o arquivo .json)
    DRIVE_ROOT_FOLDER_ID         ID da pasta raiz do acervo no Google Drive

Uso local:
    python scripts/drive_convert_comics.py --dry-run
"""

from __future__ import annotations

import argparse
import io
import json
import os
import sys
import tempfile
from pathlib import Path

from google.oauth2 import service_account
from googleapiclient.discovery import build
from googleapiclient.errors import HttpError
from googleapiclient.http import MediaFileUpload, MediaIoBaseDownload

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from convert_cbr_to_cbz import convert_archive_to_cbz, find_extractor  # noqa: E402

FOLDER_MIME = "application/vnd.google-apps.folder"
SHORTCUT_MIME = "application/vnd.google-apps.shortcut"
DRIVE_SCOPES = ["https://www.googleapis.com/auth/drive"]
CONVERTIBLE_EXTS = (".cbr", ".rar", ".cb7", ".7z")


def build_drive_service(sa_raw: str):
    """Cria cliente da Google Drive API v3 a partir do JSON ou caminho do arquivo."""
    sa_path = Path(sa_raw)
    if sa_raw.strip().startswith("{"):
        info = json.loads(sa_raw)
        creds = service_account.Credentials.from_service_account_info(
            info, scopes=DRIVE_SCOPES
        )
    elif sa_path.is_file():
        creds = service_account.Credentials.from_service_account_file(
            str(sa_path), scopes=DRIVE_SCOPES
        )
    else:
        raise ValueError("GOOGLE_SERVICE_ACCOUNT_JSON inválido (não é JSON nem arquivo existente).")

    return build("drive", "v3", credentials=creds, cache_discovery=False)


def normalize_item(raw: dict) -> dict:
    """Resolve atalhos do Drive para o alvo real mantendo o nome local."""
    if raw.get("mimeType") == SHORTCUT_MIME:
        target = raw.get("shortcutDetails") or {}
        if target.get("targetId"):
            return {
                "id": target["targetId"],
                "name": raw["name"],
                "mimeType": target.get("targetMimeType") or raw["mimeType"],
            }
    return raw


def list_children(service, folder_id: str) -> list[dict]:
    """Lista todos os itens não-excluídos dentro de uma pasta do Drive."""
    items: list[dict] = []
    page_token: str | None = None

    while True:
        resp = (
            service.files()
            .list(
                q=f"'{folder_id}' in parents and trashed = false",
                fields="nextPageToken, files(id, name, mimeType, shortcutDetails)",
                pageSize=1000,
                supportsAllDrives=True,
                includeItemsFromAllDrives=True,
                pageToken=page_token,
            )
            .execute()
        )
        for raw in resp.get("files", []):
            items.append(normalize_item(raw))
        page_token = resp.get("nextPageToken")
        if not page_token:
            break

    return items


def download_file(service, file_id: str, dest_path: Path) -> None:
    """Baixa um arquivo do Drive em streaming."""
    request = service.files().get_media(fileId=file_id, supportsAllDrives=True)
    with open(dest_path, "wb") as fh:
        downloader = MediaIoBaseDownload(fh, request, chunksize=10 * 1024 * 1024)
        done = False
        while not done:
            _, done = downloader.next_chunk()


def upload_cbz(service, parent_id: str, cbz_path: Path) -> dict:
    """Envia o arquivo .cbz para a mesma pasta no Drive via upload resumável."""
    metadata = {
        "name": cbz_path.name,
        "parents": [parent_id],
    }
    media = MediaFileUpload(
        str(cbz_path),
        mimetype="application/vnd.comicbook+zip",
        resumable=True,
        chunksize=10 * 1024 * 1024,
    )
    return (
        service.files()
        .create(
            body=metadata,
            media_body=media,
            fields="id, name, size",
            supportsAllDrives=True,
        )
        .execute()
    )


def replace_file_with_cbz(service, file_id: str, cbz_path: Path) -> dict:
    """Atualiza o arquivo original in-place para .cbz (evita storageQuotaExceeded no Meu Drive)."""
    media = MediaFileUpload(
        str(cbz_path),
        mimetype="application/vnd.comicbook+zip",
        resumable=True,
        chunksize=10 * 1024 * 1024,
    )
    return (
        service.files()
        .update(
            fileId=file_id,
            body={"name": cbz_path.name, "mimeType": "application/vnd.comicbook+zip"},
            media_body=media,
            fields="id, name, size",
            supportsAllDrives=True,
        )
        .execute()
    )


def remove_original(service, file_id: str, parent_id: str, permanent: bool) -> str:
    """Move o arquivo original para a lixeira ou desvincula da pasta se não for o dono."""
    if permanent:
        service.files().delete(fileId=file_id, supportsAllDrives=True).execute()
        return "excluído"
    try:
        service.files().update(
            fileId=file_id,
            body={"trashed": True},
            supportsAllDrives=True,
        ).execute()
        return "movido para a lixeira"
    except HttpError as exc:
        if exc.resp.status == 403:
            service.files().update(
                fileId=file_id,
                removeParents=parent_id,
                supportsAllDrives=True,
            ).execute()
            return "removido da pasta"
        raise


def is_convertible(name: str) -> bool:
    return name.lower().endswith(CONVERTIBLE_EXTS)


def process_folder(
    service,
    folder_id: str,
    extractor: str,
    *,
    path_label: str = "",
    dry_run: bool = False,
    keep_original: bool = False,
    permanent_delete: bool = False,
    stats: dict[str, int] | None = None,
) -> dict[str, int]:
    """Percorre recursivamente as pastas do Drive e converte quadrinhos não-.cbz."""
    if stats is None:
        stats = {"converted": 0, "skipped": 0, "errors": 0}

    children = list_children(service, folder_id)
    existing_cbz_stems = {
        Path(item["name"]).stem.lower()
        for item in children
        if item.get("mimeType") != FOLDER_MIME and item["name"].lower().endswith(".cbz")
    }

    for item in sorted(children, key=lambda x: x["name"].lower()):
        name = item["name"]
        rel = f"{path_label}/{name}" if path_label else name

        if item.get("mimeType") == FOLDER_MIME:
            process_folder(
                service,
                item["id"],
                extractor,
                path_label=rel,
                dry_run=dry_run,
                keep_original=keep_original,
                permanent_delete=permanent_delete,
                stats=stats,
            )
            continue

        if not is_convertible(name):
            continue

        stem = Path(name).stem
        if stem.lower() in existing_cbz_stems:
            print(f"[PULADO] Já existe .cbz para: {rel}")
            stats["skipped"] += 1
            continue

        if dry_run:
            print(f"[DRY-RUN] Converteria: {rel} -> {stem}.cbz")
            stats["converted"] += 1
            continue

        try:
            with tempfile.TemporaryDirectory() as tmp:
                tmp_dir = Path(tmp)
                src_path = tmp_dir / name
                cbz_path = tmp_dir / f"{stem}.cbz"

                print(f"[BAIXANDO] {rel}")
                download_file(service, item["id"], src_path)

                pages = convert_archive_to_cbz(src_path, cbz_path, extractor)
                if pages == 0:
                    print(f"[AVISO] Nenhuma imagem encontrada em {rel}; mantendo original.")
                    stats["skipped"] += 1
                    continue

                print(f"[ENVIANDO] {stem}.cbz ({pages} páginas)")
                replaced_in_place = False
                try:
                    uploaded = upload_cbz(service, folder_id, cbz_path)
                    if not uploaded.get("id"):
                        raise RuntimeError("Upload retornou sem ID.")
                except HttpError as upload_exc:
                    err_text = f"{upload_exc} {getattr(upload_exc, 'content', b'')}"
                    if (
                        upload_exc.resp.status == 403
                        and "storageQuotaExceeded" in err_text
                        and not keep_original
                    ):
                        uploaded = replace_file_with_cbz(service, item["id"], cbz_path)
                        if not uploaded.get("id"):
                            raise RuntimeError("Atualização in-place retornou sem ID.")
                        replaced_in_place = True
                    else:
                        raise

                if replaced_in_place:
                    print(f"[OK] {rel} -> {stem}.cbz (substituído in-place)")
                elif not keep_original:
                    action = remove_original(
                        service, item["id"], folder_id, permanent=permanent_delete
                    )
                    print(f"[OK] {rel} -> {stem}.cbz (original {action})")
                else:
                    print(f"[OK] {rel} -> {stem}.cbz (original mantido)")

                existing_cbz_stems.add(stem.lower())
                stats["converted"] += 1

        except HttpError as exc:
            stats["errors"] += 1
            reason = exc._get_reason() if hasattr(exc, "_get_reason") else str(exc)
            if exc.resp.status in (403, 404):
                print(
                    f"[ERRO PERMISSÃO] {rel}: HTTP {exc.resp.status} ({reason}). "
                    "Verifique se a Service Account tem permissão de Editor na pasta raiz do Drive."
                )
            else:
                print(f"[ERRO DRIVE] {rel}: {exc}")
        except Exception as exc:  # noqa: BLE001
            stats["errors"] += 1
            print(f"[ERRO] {rel}: {exc}")

    return stats


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Converte quadrinhos (.cbr/.rar/.cb7/.7z) no Google Drive para .cbz."
    )
    parser.add_argument(
        "--root-folder-id",
        default=os.environ.get("DRIVE_ROOT_FOLDER_ID", "").strip(),
        help="ID da pasta raiz no Drive (padrão: env DRIVE_ROOT_FOLDER_ID)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Lista os arquivos que seriam convertidos sem alterar o Drive",
    )
    parser.add_argument(
        "--keep-original",
        action="store_true",
        help="Mantém o arquivo original no Drive após enviar o .cbz",
    )
    parser.add_argument(
        "--permanent-delete",
        action="store_true",
        help="Exclui permanentemente o original em vez de mover para a lixeira",
    )
    parser.add_argument(
        "--skip-if-unconfigured",
        action="store_true",
        help="Encerra com código 0 se as variáveis de ambiente não estiverem definidas",
    )
    args = parser.parse_args()

    sa_raw = os.environ.get("GOOGLE_SERVICE_ACCOUNT_JSON", "").strip()
    if not sa_raw or not args.root_folder_id:
        msg = (
            "[AVISO] GOOGLE_SERVICE_ACCOUNT_JSON ou DRIVE_ROOT_FOLDER_ID não configurado; "
            "conversão automática pulada."
        )
        print(msg)
        return 0 if args.skip_if_unconfigured else 1

    extractor = find_extractor()
    service = build_drive_service(sa_raw)

    stats = process_folder(
        service,
        args.root_folder_id,
        extractor,
        dry_run=args.dry_run,
        keep_original=args.keep_original,
        permanent_delete=args.permanent_delete,
    )
    print(
        f"Resumo: {stats['converted']} convertido(s), "
        f"{stats['skipped']} pulado(s), {stats['errors']} erro(s)."
    )
    return 1 if stats["errors"] > 0 else 0


if __name__ == "__main__":
    raise SystemExit(main())
