"""Envia o APK compilado para uma pasta do Google Drive e imprime a URL de download.

Em pastas do "Meu Drive" pessoal, Service Accounts não possuem cota própria para
criar arquivos novos (`storageQuotaExceeded`), mas podem atualizar o conteúdo de um
arquivo já existente criado pelo dono da pasta.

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
    media = MediaFileUpload(
        str(args.apk_path),
        mimetype="application/vnd.android.package-archive",
        resumable=True,
        chunksize=10 * 1024 * 1024,
    )

    existing_apks = [
        item
        for item in list_children(service, folder_id)
        if item["name"].lower().endswith(".apk")
    ]

    file_id: str | None = None
    if existing_apks:
        target = existing_apks[0]
        try:
            updated = (
                service.files()
                .update(
                    fileId=target["id"],
                    body={"name": args.apk_path.name},
                    media_body=media,
                    fields="id, name",
                    supportsAllDrives=True,
                )
                .execute()
            )
            file_id = updated["id"]
            print(f"[OK] APK atualizado no Drive: {updated['name']}")
        except HttpError as exc:
            print(f"[AVISO] Não foi possível atualizar {target['name']}: {exc}")

    if file_id is None:
        try:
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
            print(f"[OK] APK criado no Drive: {created['name']}")
        except HttpError as exc:
            if "storageQuotaExceeded" in str(exc):
                print(
                    "[AVISO] Service Account não tem cota para criar arquivos novos no Meu Drive. "
                    "Deixe um arquivo .apk seu na pasta para o Actions atualizá-lo por cima, "
                    "ou use APK_DRIVE_URL."
                )
                return 0
            raise

    try:
        service.permissions().create(
            fileId=file_id,
            body={"type": "anyone", "role": "reader"},
            supportsAllDrives=True,
        ).execute()
    except Exception:  # noqa: BLE001
        pass

    dl_url = f"https://drive.google.com/uc?export=download&id={file_id}"
    print(f"[OK] Link direto: {dl_url}")

    gh_out = os.environ.get("GITHUB_OUTPUT")
    if gh_out:
        with open(gh_out, "a", encoding="utf-8") as fh:
            fh.write(f"drive_url={dl_url}\n")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
