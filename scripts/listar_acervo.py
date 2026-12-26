"""Lista o acervo do Drive (somente leitura) em lista.json. Não imprime títulos."""
import json
import os

from google.oauth2 import service_account
from googleapiclient.discovery import build

PASTA = 'application/vnd.google-apps.folder'
ATALHO = 'application/vnd.google-apps.shortcut'

cred = service_account.Credentials.from_service_account_info(
    json.loads(os.environ['GOOGLE_SERVICE_ACCOUNT_JSON']),
    scopes=['https://www.googleapis.com/auth/drive.readonly'],
)
drive = build('drive', 'v3', credentials=cred, cache_discovery=False)

saida, vistas, falhas = [], set(), 0
fila = [(os.environ['DRIVE_ROOT_FOLDER_ID'], [])]
while fila:
    pasta, caminho = fila.pop()
    if pasta in vistas or len(caminho) > 7:
        continue
    vistas.add(pasta)
    token = None
    while True:
        try:
            r = drive.files().list(
                q=f"'{pasta}' in parents and trashed = false",
                fields='nextPageToken, files(id, name, mimeType, size, md5Checksum, shortcutDetails)',
                pageSize=1000, pageToken=token,
                supportsAllDrives=True, includeItemsFromAllDrives=True,
            ).execute(num_retries=4)
        except Exception as e:  # a mensagem pode ter nomes: só o tipo vai ao registro
            falhas += 1
            print('pasta não lida:', type(e).__name__)
            break
        for f in r.get('files', []):
            alvo = f.get('shortcutDetails', {})
            atalho = f['mimeType'] == ATALHO
            tipo = alvo.get('targetMimeType') if atalho else f['mimeType']
            onde = caminho + [f['name']]
            saida.append({'p': onde, 'dir': tipo == PASTA, 'atalho': atalho,
                          'tam': f.get('size'), 'md5': f.get('md5Checksum')})
            if tipo == PASTA:
                fila.append((alvo.get('targetId') if atalho else f['id'], onde))
        token = r.get('nextPageToken')
        if not token:
            break

with open('lista.json', 'w', encoding='utf-8') as arq:
    json.dump(saida, arq, ensure_ascii=False)
print('itens:', len(saida), 'pastas:', len(vistas), 'falhas:', falhas)
