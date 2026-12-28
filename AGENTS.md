# Agentes del proyecto SOFA

## Claude Code (Anthropic Opus 4.7)
- Dominio: backend (Supabase), migraciones, RLS, Edge Functions, Storage, QA backend.
- Prohibido: frontend JS/CSS, index.html, sw.js, js/version.js, GH Actions workflows.
- Session branch pattern: `claude/<topic>-<slug>`.
- Fuente de verdad de reglas: `CLAUDE.md`.

## ChatGPT Codex
- Dominio: frontend JS/CSS, HTML, UX, coordinación entre agentes, visual QA.
- Prohibido: migraciones SQL, funciones RPC, políticas RLS, Edge Functions.
- Session branch pattern: `codex/<topic>-<slug>`.

## Humano (Gustavo)
- Autoridad final. Aprueba merges, cambios en producción, decisiones de negocio.
- Palabras clave: "Fusiona" / "Fusiona el PR N" para autorizar un merge.

## Reglas de escalación
- Conflicto de dominio → se escala a Gustavo.
- Hallazgo en dominio ajeno → issue, no PR, asignado al agente responsable.
