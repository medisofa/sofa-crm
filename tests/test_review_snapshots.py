import tempfile
import unittest
from pathlib import Path

from scripts.review_snapshots import inspect_sql, review


class SnapshotTest(unittest.TestCase):
    def test_missing_separator(self):
        sql = """-- Prueba sintética
CREATE FUNCTION public.f() RETURNS int LANGUAGE sql AS $function$SELECT 1$function$
-- Sin separador
CREATE TABLE public.a (id int);"""
        parsed, issue = inspect_sql(sql)
        self.assertEqual(len(parsed), 2)
        self.assertEqual(issue["candidate_lines"], [2])
        self.assertEqual(issue["line"], 4)
        self.assertIsNone(inspect_sql(sql.replace("1$function$", "1$function$;"))[1])

    def test_other_error_is_not_hidden(self):
        statements, issue = inspect_sql("CREATE TABLE public.b (x int,);")
        self.assertFalse(statements)
        self.assertNotIn("candidate_lines", issue)

    def test_duplicates_and_input_unchanged(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for n, kind in enumerate(["int", "text"]):
                sql = f"""CREATE TABLE public.a (id {kind});
                CREATE POLICY read_a ON public.a USING (id IS NOT NULL);"""
                (root / f"{n}_snapshot.sql").write_text(sql)
            before = {p: p.read_bytes() for p in root.iterdir()}
            report = review(root)
            self.assertEqual(report["public_tables"], 1)
            self.assertIn("id", report["repeated_tables"]["a"]["differences"][0]["changes"])
            self.assertEqual(report["repeated_policies"]["a.read_a"]["variants"], 1)
            self.assertEqual(before, {p: p.read_bytes() for p in root.iterdir()})

    def test_active_and_archived_sql(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / '1_active.sql').write_text('SELECT 1;')
            for folder in ['legacy', 'snapshots']:
                (root / folder).mkdir()
                (root / folder / 'a_snapshot.sql').write_text('SELECT FROM;')
            report = review(root)
            self.assertEqual(report['active_files'], 1)
            self.assertEqual(report['active_errors'], {})
            self.assertEqual(len(report['syntax_errors']), 2)
            (root / '1_active.sql').write_text('SELECT FROM;')
            self.assertIn('1_active.sql', review(root)['active_errors'])
