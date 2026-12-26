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
