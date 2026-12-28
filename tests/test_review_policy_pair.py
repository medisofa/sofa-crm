from pathlib import Path
from tempfile import TemporaryDirectory
from scripts.review_policy_pair import local_pair
import unittest
from scripts.review_policy_pair import FORWARD, ROLLBACK, declarations, review


def example(role, condition='true', name='example'):
    return f"""BEGIN;
    DROP POLICY IF EXISTS {name} ON public.sample;
    CREATE POLICY {name} ON public.sample FOR SELECT TO {role} USING ({condition});
    COMMIT;"""


class PolicyPairTest(unittest.TestCase):
    def compare(self, down, path=ROLLBACK):
        return review(example('authenticated'), down, FORWARD, path)

    def test_numbered_rollback_after_forward(self):
        result = self.compare('-- Solo uso manual\n' + example('PUBLIC'))
        self.assertTrue(result['rollback_follows_forward'])
        self.assertEqual(result['differences_except_roles'], [])
        self.assertEqual(result['unpaired'], [])

    def test_manual_path(self):
        result = self.compare(example('PUBLIC'), 'manual/20270204000001_rollback.sql')
        self.assertFalse(result['both_in_migrations'])
        self.assertIsNone(result['rollback_version'])

    def test_changed_condition(self):
        result = self.compare(example('PUBLIC', 'false'))
        self.assertEqual(result['differences_except_roles'], ['public.sample.example'])

    def test_unpaired_policies(self):
        result = self.compare(example('PUBLIC', name='different'))
        self.assertEqual(len(result['unpaired']), 2)

    def test_wrong_drop_and_role(self):
        with self.assertRaises(ValueError):
            declarations(example('PUBLIC').replace('EXISTS example', 'EXISTS other'), True)
        with self.assertRaises(ValueError):
            declarations(example('authenticated, PUBLIC'), False)

    def test_missing_commit(self):
        with self.assertRaises(ValueError):
            declarations(example('PUBLIC').replace('COMMIT;', ''), True)

    def test_local_requires_one_rollback(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / FORWARD).parent.mkdir(parents=True)
            (root / FORWARD).write_text(example('authenticated'))
            with self.assertRaises(ValueError):
                local_pair(root)
            manual = root / 'supabase/rollbacks' / Path(ROLLBACK).name
            manual.parent.mkdir()
            manual.write_text(example('PUBLIC'))
            self.assertFalse(local_pair(root)['both_in_migrations'])
            (root / ROLLBACK).write_text(example('PUBLIC'))
            with self.assertRaises(ValueError):
                local_pair(root)

    def test_archived_rollback_with_synced_forward(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            archive = root / 'supabase/migrations/snapshots'
            archive.mkdir(parents=True)
            (archive / Path(ROLLBACK).name).write_text(example('PUBLIC'))
            (archive / Path(FORWARD).name).write_text(example('authenticated'))
            active = archive.parent / '20261226193659_etapa03_policies_to_authenticated.sql'
            active.write_text(example('authenticated'))
            result = local_pair(root)
            self.assertEqual(result['forward_version'], 20261226193659)
            self.assertIsNone(result['rollback_version'])
            (root / ROLLBACK).write_text(example('PUBLIC'))
            with self.assertRaises(ValueError):
                local_pair(root)
