"""Extrai metadados de ComicInfo.xml de capítulos .cbz/.zip no Drive e preenche sagas vazias.

Roda no GitHub Actions após o `drive-scan` para não consumir CPU/memória da Edge Function.
"""

from __future__ import annotations

import argparse
import io
import json
import os
import struct
import sys
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path

from google.auth.transport.requests import Request
from google.oauth2 import service_account

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from drive_convert_comics import DRIVE_SCOPES, rotulo  # noqa: E402


def _normalize_secret(raw: str, json_field: str) -> str:
    val = raw.strip()
    if val.startswith("{"):
        try:
            parsed = json.loads(val)
            if isinstance(parsed, dict) and json_field in parsed:
                val = str(parsed[json_field]).strip()
        except json.JSONDecodeError:
            pass
    return "".join(val.splitlines()).strip()


def _supabase_req(
    supabase_url: str,
    service_key: str,
    path: str,
    *,
    method: str = "GET",
    body: dict | None = None,
) -> object:
    url = f"{supabase_url.rstrip('/')}/rest/v1/{path}"
    data = json.dumps(body).encode("utf-8") if body is not None else None
    headers = {
        "apikey": service_key,
        "Content-Type": "application/json",
        "User-Agent": "AlexandriaComicInfo/1.0",
    }
    if service_key.startswith("eyJ"):
        headers["Authorization"] = f"Bearer {service_key}"
    if method in ("PATCH", "POST"):
        headers["Prefer"] = "return=minimal"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            raw = resp.read()
            return json.loads(raw.decode("utf-8")) if raw else None
    except urllib.error.HTTPError as exc:
        err_body = exc.read().decode("utf-8", errors="replace")
        print(f"[ERRO SUPABASE] HTTP {exc.code} em {method} {path}: {err_body}", file=sys.stderr)
        raise


def _drive_range(access_token: str, file_id: str, start: int, end: int) -> bytes | None:
    url = f"https://www.googleapis.com/drive/v3/files/{urllib.parse.quote(file_id)}?alt=media&supportsAllDrives=true"
    req = urllib.request.Request(
        url,
        headers={
            "Authorization": f"Bearer {access_token}",
            "Range": f"bytes={start}-{end}",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.read()
    except urllib.error.HTTPError:
        return None


def _extract_comicinfo_xml(access_token: str, file_id: str, total_size: int) -> str | None:
    if total_size < 22:
        return None
    tail_start = max(0, total_size - 65536)
    tail = _drive_range(access_token, file_id, tail_start, total_size - 1)
    if not tail:
        return None

    eocd = tail.rfind(b"PK\x05\x06")
    if eocd < 0 or eocd + 22 > len(tail):
        return None

    cd_size, cd_offset = struct.unpack_from("<II", tail, eocd + 12)
    cd_local = cd_offset - tail_start
    if cd_local < 0 or cd_local + cd_size > len(tail):
        return None

    pos = cd_local
    cd_end = cd_local + cd_size
    found = None
    while pos + 46 <= cd_end:
        if tail[pos : pos + 4] != b"PK\x01\x02":
            break
        method, = struct.unpack_from("<H", tail, pos + 10)
        comp_size, = struct.unpack_from("<I", tail, pos + 20)
        name_len, extra_len, comment_len = struct.unpack_from("<HHH", tail, pos + 28)
        local_offset, = struct.unpack_from("<I", tail, pos + 42)
        name = tail[pos + 46 : pos + 46 + name_len].decode("utf-8", errors="ignore")
        if name.lower().endswith("comicinfo.xml") and 0 < comp_size < 262144:
            found = (method, comp_size, local_offset)
            break
        pos += 46 + name_len + extra_len + comment_len

    if not found:
        return None

    method, comp_size, local_offset = found
    chunk = _drive_range(
        access_token,
        file_id,
        local_offset,
        local_offset + 30 + 512 + comp_size - 1,
    )
    if not chunk or len(chunk) < 30 or chunk[:4] != b"PK\x03\x04":
        return None

    nlen, elen = struct.unpack_from("<HH", chunk, 26)
    data_start = 30 + nlen + elen
    slice_bytes = chunk[data_start : data_start + comp_size]
    if method == 0:
        raw_xml = slice_bytes
    elif method == 8:
        try:
            raw_xml = zlib.decompress(slice_bytes, -zlib.MAX_WBITS)
        except zlib.error:
            return None
    else:
        return None
    return raw_xml.decode("utf-8", errors="replace")


def _parse_comicinfo(xml_text: str) -> dict[str, object]:
    root = ET.fromstring(xml_text)

    def _txt(tag: str) -> str:
        el = root.find(tag)
        return (el.text or "").strip() if el is not None else ""

    sinopse = _txt("Summary")
    autor = _txt("Writer") or _txt("Penciller")
    raw_tags = ",".join(filter(None, [_txt("Tags"), _txt("Genre")]))
    tags = []
    seen = set()
    for part in raw_tags.replace(";", ",").split(","):
        t = part.strip()
        if t and t.lower() not in seen:
            seen.add(t.lower())
            tags.append(t)
        if len(tags) >= 12:
            break
    return {"sinopse": sinopse, "autor": autor, "tags": tags}


def main() -> int:
    parser = argparse.ArgumentParser(description="Preenche metadados de sagas via ComicInfo.xml.")
    parser.add_argument("--skip-if-unconfigured", action="store_true")
    parser.add_argument("--limit", type=int, default=25)
    args = parser.parse_args()

    sa_raw = os.environ.get("GOOGLE_SERVICE_ACCOUNT_JSON", "").strip()
    supa_url = _normalize_secret(os.environ.get("SUPABASE_URL", ""), "SUPABASE_URL")
    supa_key = _normalize_secret(
        os.environ.get("SUPABASE_SERVICE_ROLE_KEY", ""),
        "SUPABASE_SERVICE_ROLE_KEY",
    )
    if not sa_raw or not supa_url or not supa_key:
        print("[AVISO] Secrets do Supabase/Drive não configurados; ComicInfo.xml pulado.")
        return 0 if args.skip_if_unconfigured else 1

    if sa_raw.startswith("{"):
        creds = service_account.Credentials.from_service_account_info(
            json.loads(sa_raw), scopes=DRIVE_SCOPES
        )
    else:
        creds = service_account.Credentials.from_service_account_file(
            sa_raw, scopes=DRIVE_SCOPES
        )
    creds.refresh(Request())
    access_token = creds.token

    sagas = _supabase_req(
        supa_url,
        supa_key,
        f"sagas?select=id,titulo,sinopse,autor,tags,capitulos(drive_file_id,tamanho_bytes,numero)&or=(sinopse.is.null,sinopse.eq.,autor.is.null,autor.eq.)&limit={args.limit}",
    )
    if not isinstance(sagas, list):
        return 0

    updated = 0
    for saga in sagas:
        caps = sorted(
            saga.get("capitulos") or [],
            key=lambda c: c.get("numero") or 0,
        )
        cbz = next(
            (c for c in caps if c.get("drive_file_id") and c.get("tamanho_bytes")),
            None,
        )
        if not cbz:
            continue

        try:
            xml_text = _extract_comicinfo_xml(
                access_token, cbz["drive_file_id"], int(cbz["tamanho_bytes"])
            )
        except (struct.error, ValueError):
            continue
        if not xml_text:
            continue

        try:
            info = _parse_comicinfo(xml_text)
        except ET.ParseError:
            continue

        patch: dict[str, object] = {}
        if not (saga.get("sinopse") or "").strip() and info["sinopse"]:
            patch["sinopse"] = info["sinopse"]
        if not (saga.get("autor") or "").strip() and info["autor"]:
            patch["autor"] = info["autor"]
        if not (saga.get("tags") or []) and info["tags"]:
            patch["tags"] = info["tags"]

        if patch:
            _supabase_req(
                supa_url,
                supa_key,
                f"sagas?id=eq.{saga['id']}",
                method="PATCH",
                body=patch,
            )
            updated += 1
            print(f"[OK] Metadados preenchidos: {rotulo(str(saga.get('titulo')), saga['id'])}")

    print(f"ComicInfo.xml: {updated} saga(s) atualizada(s).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
