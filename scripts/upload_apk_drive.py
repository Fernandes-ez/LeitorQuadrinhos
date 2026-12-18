"""Envia o APK compilado para uma pasta do Google Drive e imprime a URL de download.

Variáveis de ambiente:
    GOOGLE_SERVICE_ACCOUNT_JSON  JSON da Service Account
    APK_DRIVE_FOLDER_ID          ID da pasta de APKs no Google Drive
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from googleapiclient.errors import HttpError
from googleapiclient.http import MediaFileUpload

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from drive_convert_comics import build_drive_service, list_children  # noqa: E402


def _remove_old_apk(service, file_id: str, folder_id: str, name: str) -> None:
    try:
        service.files().update(
            fileId=file_id,
            body={"trashed": True},
            supportsAllDrives=True,
        ).execute()
    except HttpError as exc:
        if exc.resp.status == 403:
            try:
                service.files().update(
                    fileId=file_id,
                    removeParents=folder_id,
                    supportsAllDrives=True,
                ).execute()
            except HttpError:
                print(f"[AVISO] Sem permissão para remover APK antigo ({name}); mantendo na pasta.")
        else:
            raise


def main() -> int:
    parser = argparse.ArgumentParser(description="Faz upload de APK para o Google Drive.")
    parser.add_argument("apk_path", type=Path, help="Caminho do arquivo .apk")
    parser.add_argument(
        "--skip-if-unconfigured",
        action="store_true",
        help="Encerra com código 0 se as variáveis não estiverem definidas",
    )
    args = parser.parse_args()

    sa_raw = os.environ.get("GOOGLE_SERVICE_ACCOUNT_JSON", "").strip()
    folder_id = os.environ.get("APK_DRIVE_FOLDER_ID", "").strip()
    if not sa_raw or not folder_id:
        print("[AVISO] GOOGLE_SERVICE_ACCOUNT_JSON ou APK_DRIVE_FOLDER_ID não configurado.")
        return 0 if args.skip_if_unconfigured else 1

    if not args.apk_path.is_file():
        print(f"[ERRO] APK não encontrado: {args.apk_path}")
        return 1

    service = build_drive_service(sa_raw)

    # Remove APKs antigos na pasta antes de subir o novo
    for item in list_children(service, folder_id):
        if item["name"].lower().endswith(".apk"):
            _remove_old_apk(service, item["id"], folder_id, item["name"])

    media = MediaFileUpload(
        str(args.apk_path),
        mimetype="application/vnd.android.package-archive",
        resumable=True,
        chunksize=10 * 1024 * 1024,
    )
    created = (
        service.files()
        .create(
            body={"name": args.apk_path.name, "parents": [folder_id]},
            media_body=media,
            fields="id, name",
            supportsAllDrives=True,
        )
        .execute()
    )
    file_id = created["id"]

    # Tenta garantir leitura pública pelo link (ignora se a pasta já herdar)
    try:
        service.permissions().create(
            fileId=file_id,
            body={"type": "anyone", "role": "reader"},
            supportsAllDrives=True,
        ).execute()
    except Exception:  # noqa: BLE001
        pass

    dl_url = f"https://drive.google.com/uc?export=download&id={file_id}"
    print(f"[OK] APK enviado ao Drive: {created['name']} -> {dl_url}")

    gh_out = os.environ.get("GITHUB_OUTPUT")
    if gh_out:
        with open(gh_out, "a", encoding="utf-8") as fh:
            fh.write(f"drive_url={dl_url}\n")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
