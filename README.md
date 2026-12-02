# Leitor de Quadrinhos (Clube Privado)

App Flutter (Android/iOS, celular e tablet) para leitura de `.cbz` num clube privado.
Arquivos no Google Drive privado (Service Account) e dados no Supabase (Postgres, Auth, RLS).

## Estrutura
- `supabase/schema.sql`: tabelas do banco.
- `app/`: app Flutter (a criar com `flutter create`).

## Fases
1. Infraestrutura (Supabase, SQL, Service Account)
2. Autenticação e Admin (login fechado, aparelhos, escaneador do Drive)
3. Catálogo, busca e recomendações
4. Leitor e downloads
5. Polimento e diferenciais

> Segredos (chaves Supabase, JSON da Service Account) nunca vão para o repositório.
