"""Validación estática del par de archivos de #413. No abre conexiones SQL."""
import argparse
import json
import re
import subprocess
from copy import copy
from pathlib import Path, PurePosixPath

from pglast import ast, parse_sql
from pglast.enums import ObjectType, RoleSpecType, TransactionStmtKind

REVISION = '30670498821891cd63d5eed033490d1bb0864cac'
FORWARD = 'supabase/migrations/20270204000000_etapa03_policies_to_authenticated.sql'
ROLLBACK = 'supabase/migrations/20270204000001_etapa03_policies_rollback.sql'


def declarations(sql, public):
    statements = [s.stmt for s in parse_sql(sql)]
    if (len(statements) < 4 or len(statements) % 2
            or not isinstance(statements[0], ast.TransactionStmt)
            or statements[0].kind != TransactionStmtKind.TRANS_STMT_BEGIN
            or not isinstance(statements[-1], ast.TransactionStmt)
            or statements[-1].kind != TransactionStmtKind.TRANS_STMT_COMMIT):
        raise ValueError('Se esperaba una transacción con pares DROP y CREATE')
    result = {}
    for drop, create in zip(statements[1:-1:2], statements[2:-1:2]):
        if not (isinstance(drop, ast.DropStmt) and drop.removeType == ObjectType.OBJECT_POLICY
                and len(drop.objects) == 1 and isinstance(create, ast.CreatePolicyStmt)):
            raise ValueError('Sentencia inesperada')
        key = (create.table.schemaname, create.table.relname, create.policy_name)
        if key[0] != 'public' or key != tuple(part.sval for part in drop.objects[0]):
            raise ValueError('Tabla o política distinta entre DROP y CREATE')
        if key in result:
            raise ValueError('Política repetida')
        roles = create.roles
        if len(roles) != 1 or not (roles[0].roletype == RoleSpecType.ROLESPEC_PUBLIC
                                   if public else roles[0].rolename == 'authenticated'):
            raise ValueError('Rol inesperado')
        result[key] = create
    return result


def version(path):
    file = PurePosixPath(path)
    if file.parent == PurePosixPath('supabase/migrations'):
        match = re.fullmatch(r'([0-9]+)_.+\.sql', file.name)
        if match:
            return int(match[1])
    return None


def review(forward, rollback, forward_path, rollback_path):
    up = declarations(forward, False)
    down = declarations(rollback, True)
    mismatches = []
    for key in sorted(up.keys() & down.keys()):
        candidate = copy(down[key])
        candidate.roles = up[key].roles
        if candidate != up[key]:
            mismatches.append('.'.join(key))
    fv, rv = version(forward_path), version(rollback_path)
    return {
        'tables': len({k[1] for k in up}), 'forward_count': len(up), 'rollback_count': len(down),
        'policies': sorted('.'.join(k) for k in up),
        'unpaired': sorted('.'.join(k) for k in up.keys() ^ down.keys()),
        'differences_except_roles': mismatches,
        'forward_version': fv, 'rollback_version': rv,
        'both_in_migrations': fv is not None and rv is not None,
        'rollback_follows_forward': fv is not None and rv is not None and rv > fv,
        'sql_executed': False
    }


def read(path):
    return subprocess.check_output(['git', 'show', REVISION + ':' + path],
                                   cwd=Path(__file__).resolve().parents[1], text=True)


def local_pair(root):
    # Detectar también una copia olvidada junto a la migración de avance.
    migrations = root / 'supabase/migrations'
    forwards = list(migrations.glob('[0-9]*_etapa03_policies_to_authenticated.sql'))
    if len(forwards) != 1:
        raise ValueError('Se requiere un único avance activo')
    candidates = [*migrations.glob('[0-9]*_etapa03_policies_rollback.sql'),
                  migrations / 'snapshots' / Path(ROLLBACK).name, root / 'supabase/rollbacks' / Path(ROLLBACK).name]
    existing = [p for p in candidates if p.is_file()]
    if len(existing) != 1:
        raise ValueError('Se requiere una única copia de la reversión')
    down = existing[0]
    return review(forwards[0].read_text(encoding='utf-8'), down.read_text(encoding='utf-8'),
                  forwards[0].relative_to(root).as_posix(), down.relative_to(root).as_posix())


def failed(report):
    return bool(report['forward_version'] is None or report['rollback_version'] is not None
                or report['unpaired'] or report['differences_except_roles']
                or report['forward_count'] != 29 or report['tables'] != 19)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--local', action='store_true', help='Verificar la copia de trabajo')
    args = parser.parse_args()
    if args.local:
        report = local_pair(Path(__file__).resolve().parents[1])
    else:
        report = review(read(FORWARD), read(ROLLBACK), FORWARD, ROLLBACK)
    print(json.dumps(dict(revision='local' if args.local else REVISION, **report), indent=2))
    raise SystemExit(int(failed(report)))
