"""Compara el alcance de #410 con las declaraciones CREATE POLICY de #411."""
import json
import subprocess
from collections import defaultdict
from pathlib import Path

from pglast import parse_sql, scan
from pglast.enums import RoleSpecType

BASE = 'e3f465356a2dc6b5180bf1fe62fd188aca6da41d'
HEAD = '98a88af17b376e3672f6784d3287a964fcb2fa22'
ROOT = Path(__file__).resolve().parents[1]
# Transcripción de la tabla de #410 (a956a62), expandiendo sus abreviaturas.
EXPECTED = {
    'appointments': 'appointments_select',
    'assistant_scopes': 'assistant_scopes_select',
    'contacts': 'contacts_clinica_propio',
    'glosa_cause_catalog': 'glosa_cause_catalog_read',
    'hospital_report_log': 'hospital_report_log_insert hospital_report_log_select',
    'marketing_activities': 'marketing_activities_rw',
    'marketing_materials': 'marketing_materials_rw',
    'message_queue': 'message_queue_select',
    'office_receptions': 'office_receptions_clinica_propio',
    'patients': 'patients_select',
    'provider_blocks': 'provider_blocks_select',
    'provider_schedules': 'provider_schedules_select',
    'reception_scopes': 'reception_scopes_select',
    'rpc_idempotency': 'rpc_idempotency_no_delete rpc_idempotency_no_insert rpc_idempotency_no_update rpc_idempotency_read',
    'simon_requests': 'simon_requests_clinica_propio simon_requests_insert simon_requests_select simon_requests_update',
    'support_view_sessions': 'support_view_sessions_delete support_view_sessions_insert support_view_sessions_select support_view_sessions_update',
    'tariff_import_log': 'tariff_import_log_clinica_propio',
    'trusted_devices': 'td_select_own',
    'user_onboarding': 'user_onboarding_self_sel',
}


def policies(sql):
    # No interpretar sentencias dentro de comentarios ni cuerpos de funciones.
    tokens = [t for t in scan(sql) if t.name not in ('SQL_COMMENT', 'C_COMMENT')]
    for i, token in enumerate(tokens[:-1]):
        if token.name != 'CREATE' or tokens[i+1].name != 'POLICY':
            continue
        end = next((t.end+1 for t in tokens[i:] if sql[t.start:t.end+1] == ';'), len(sql))
        stmt = parse_sql(sql[token.start:end])[0].stmt
        key = f'{stmt.table.schemaname}.{stmt.table.relname}.{stmt.policy_name}'
        yield key, stmt


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT, text=True)


def collect(ref):
    result = defaultdict(dict)
    files = git('ls-tree', '-r', '--name-only', ref, 'supabase/migrations').splitlines()
    for file in sorted(f for f in files if f.endswith('_snapshot.sql')):
        for name, stmt in policies(git('show', f'{ref}:{file}')):
            if file in result[name]:
                raise ValueError(f'Declaración duplicada dentro de {file}: {name}')
            result[name][file] = stmt
    return result


def role(stmt):
    return ['PUBLIC' if r.roletype == RoleSpecType.ROLESPEC_PUBLIC else r.rolename
            for r in stmt.roles]


def compare(before, after, expected):
    changed, unexpected, pending, absent = [], [], [], sorted(expected - after.keys())
    for key in sorted(before.keys() | after.keys()):
        old, new = before.get(key, {}), after.get(key, {})
        for file in sorted(old.keys() | new.keys()):
            a, b = old.get(file), new.get(file)
            label = [key, file]
            if key in expected and b and role(b) != ['authenticated']:
                pending.append([*label, role(b)])
            if a == b:
                continue
            if (key in expected and a and b and role(a) == ['PUBLIC']
                    and role(b) == ['authenticated'] and same_except_roles(a, b)):
                changed.append(label)
            else:
                unexpected.append(label)
    return dict(changed=changed, unexpected=unexpected, pending=pending, absent=absent)


def same_except_roles(a, b):
    from copy import copy
    normalized = copy(a)
    normalized.roles = b.roles
    return normalized == b


if __name__ == '__main__':
    expected = {f'public.{table}.{policy}' for table, names in EXPECTED.items()
                for policy in names.split()}
    result = compare(collect(BASE), collect(HEAD), expected)
    print(json.dumps(dict(base=BASE, head=HEAD, expected=len(expected), **result), indent=2))
    raise SystemExit(int(any(result[k] for k in ('unexpected', 'pending', 'absent'))))
