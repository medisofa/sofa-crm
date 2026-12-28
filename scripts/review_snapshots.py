"""Diagnóstico local de snapshots con pglast 8.9. Nunca conecta a PostgreSQL."""
import json
from collections import defaultdict
from pathlib import Path

from pglast import ast, parse_sql, scan
from pglast.parser import ParseError
from pglast.stream import RawStream


def inspect_sql(sql):
    """Separar errores originales de hipótesis comprobadas en memoria."""
    try:
        return parse_sql(sql), None
    except ParseError as error:
        offset = error.args[1]
        issue = {"error": error.args[0], "line": sql.count("\n", 0, offset) + 1
                 if isinstance(offset, int) and offset >= 0 else None}
    try:
        tokens = [t for t in scan(sql) if t.name not in ("SQL_COMMENT", "C_COMMENT")]
        cuts = [t.end + 1 for t, after in zip(tokens, tokens[1:])
                if t.name == "SCONST" and sql.startswith("$function$", t.start)
                and after.name == "CREATE"]
        if cuts:
            candidate = sql
            for pos in reversed(cuts):
                candidate = candidate[:pos] + ";" + candidate[pos:]
            parsed = parse_sql(candidate)
            issue["candidate_lines"] = [sql.count("\n", 0, pos) + 1 for pos in cuts]
            return parsed, issue
    except ParseError:
        pass
    return (), issue


def review(directory):
    tables = defaultdict(list)
    policies = defaultdict(list)
    files = sorted(directory.rglob("*_snapshot.sql"))
    if not files:
        raise ValueError("No hay snapshots SQL")
    errors = {}
    for path in files:
        sql = path.read_text(encoding="utf-8")
        statements, issue = inspect_sql(sql)
        if issue:
            errors[path.relative_to(directory).as_posix()] = issue
        for raw in statements:
            stmt = raw.stmt
            if isinstance(stmt, ast.CreateStmt) and stmt.relation.schemaname == "public":
                columns = {c.colname: RawStream()(c.typeName) for c in stmt.tableElts or ()
                           if isinstance(c, ast.ColumnDef)}
                tables[stmt.relation.relname].append((path.relative_to(directory).as_posix(), columns))
            elif isinstance(stmt, ast.CreatePolicyStmt) and stmt.table.schemaname == "public":
                key = stmt.table.relname + "." + stmt.policy_name
                policies[key].append((path.relative_to(directory).as_posix(), RawStream()(stmt)))

    duplicates = {}
    for table, versions in sorted(tables.items()):
        if len(versions) < 2:
            continue
        first = versions[0][1]
        differences = []
        for file, columns in versions[1:]:
            changed = {col: [first.get(col), columns.get(col)]
                       for col in sorted(first.keys() | columns.keys())
                       if first.get(col) != columns.get(col)}
            if changed:
                differences.append({"file": file, "changes": changed})
        duplicates[table] = {"files": [v[0] for v in versions], "differences": differences}
    repeated = {key: {"files": [v[0] for v in values],
                      "variants": len({v[1] for v in values})}
                for key, values in sorted(policies.items()) if len(values) > 1}
    active = sorted(directory.glob("*.sql"))
    active_errors = {}
    for path in active:
        try:
            parse_sql(path.read_text(encoding="utf-8"))
        except ParseError as error:
            active_errors[path.name] = str(error)
    return {"active_files": len(active), "active_errors": active_errors,
            "snapshots": len(files), "syntax_errors": errors,
            "incomplete": [name for name, issue in errors.items() if "candidate_lines" not in issue],
            "public_tables": len(tables), "repeated_tables": duplicates,
            "repeated_policies": repeated}


if __name__ == "__main__":
    result = review(Path(__file__).resolve().parents[1] / "supabase/migrations")
    print(json.dumps(result, indent=2, ensure_ascii=False))
    raise SystemExit(1 if result["syntax_errors"] or result["active_errors"] else 0)
