"""Converte arquivos .cbr (RAR) de uma pasta (recursivamente) para .cbz (ZIP) sem perda de qualidade.

Uso:
    python scripts/convert_cbr_to_cbz.py "G:\\Meu Drive\\Base de Quadrinhos"
    python scripts/convert_cbr_to_cbz.py "G:\\Meu Drive\\Base de Quadrinhos" --delete-original

Requer 7-Zip (`7z`) ou `unrar` instalado no sistema.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".gif"}


def find_extractor() -> str:
    for candidate in ("7z", "7za", "unrar"):
        found = shutil.which(candidate)
        if found:
            return found
    for win_path in (
        r"C:\Program Files\7-Zip\7z.exe",
        r"C:\Program Files (x86)\7-Zip\7z.exe",
        r"C:\Program Files\WinRAR\UnRAR.exe",
    ):
        if Path(win_path).exists():
            return win_path
    raise SystemExit(
        "Erro: 7-Zip (7z.exe) ou UnRAR não encontrado. Instale o 7-Zip e tente novamente."
    )


def convert_archive_to_cbz(src_path: Path, cbz_path: Path, extractor: str) -> int:
    """Extrai imagens de um arquivo compactado (.cbr/.rar/.7z/.cb7) e grava em .cbz."""
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        cmd = (
            [extractor, "x", "-y", f"-o{tmp_dir}", str(src_path)]
            if "7z" in Path(extractor).name.lower()
            else [extractor, "x", "-y", str(src_path), str(tmp_dir)]
        )
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(res.stderr.strip() or res.stdout.strip() or f"exit {res.returncode}")

        files = sorted(
            p
            for p in tmp_dir.rglob("*")
            if p.is_file() and p.suffix.lower() in IMAGE_EXTS
        )
        if not files:
            return 0

        with zipfile.ZipFile(cbz_path, "w", compression=zipfile.ZIP_STORED) as zf:
            for img in files:
                zf.write(img, arcname=img.relative_to(tmp_dir).as_posix())

        return len(files)


def convert_file(cbr_path: Path, extractor: str, delete_original: bool) -> None:
    cbz_path = cbr_path.with_suffix(".cbz")
    if cbz_path.exists():
        print(f"[PULADO] Já existe: {cbz_path.name}")
        return

    try:
        page_count = convert_archive_to_cbz(cbr_path, cbz_path, extractor)
    except RuntimeError as exc:
        print(f"[ERRO] {cbr_path.name}: {exc}")
        return

    if page_count == 0:
        print(f"[AVISO] Nenhuma imagem encontrada em {cbr_path.name}")
        return

    print(f"[OK] {cbr_path.name} -> {cbz_path.name} ({page_count} páginas)")
    if delete_original:
        cbr_path.unlink()


def main() -> None:
    parser = argparse.ArgumentParser(description="Converte .cbr para .cbz recursivamente.")
    parser.add_argument("root", type=Path, help="Pasta raiz dos quadrinhos")
    parser.add_argument(
        "--delete-original",
        action="store_true",
        help="Remove o .cbr original após converter com sucesso",
    )
    args = parser.parse_args()

    if not args.root.exists():
        raise SystemExit(f"Pasta não encontrada: {args.root}")

    extractor = find_extractor()
    cbr_files = sorted(args.root.rglob("*.cbr"))
    print(f"Encontrados {len(cbr_files)} arquivo(s) .cbr em {args.root}")

    for cbr in cbr_files:
        convert_file(cbr, extractor, args.delete_original)


if __name__ == "__main__":
    main()
