import unittest

from scripts.compare_snapshot_policies import compare, policies


class ComparisonTest(unittest.TestCase):
    key = 'public.example.read_example'

    def sample(self, clause='', predicate='true'):
        sql = f'CREATE POLICY read_example ON public.example FOR SELECT {clause} USING ({predicate});'
        return dict(policies(sql))[self.key]

    def check(self, original, candidate):
        return compare({self.key: original}, {self.key: candidate}, {self.key})

    def test_ignore_comments_and_function_bodies(self):
        sql = """-- CREATE POLICY x ON public.example;
        /* CREATE POLICY y ON public.example; */
        DO $$ BEGIN RAISE NOTICE 'CREATE POLICY z ON public.example;'; END $$;"""
        self.assertEqual(list(policies(sql)), [])

    def test_implicit_public_and_repeated_declarations(self):
        original = {'a': self.sample(), 'b': self.sample('TO PUBLIC')}
        candidate = {'a': self.sample(), 'b': self.sample('TO authenticated')}
        result = self.check(original, candidate)
        self.assertEqual(result['pending'], [[self.key, 'a', ['PUBLIC']]])
        self.assertEqual(result['changed'], [[self.key, 'b']])
        self.assertEqual(result['unexpected'], [])

    def test_different_condition_or_additional_role(self):
        for new in [self.sample('TO authenticated', 'false'), self.sample('TO authenticated, anon')]:
            result = self.check({'a': self.sample()}, {'a': new})
            self.assertEqual(result['unexpected'], [[self.key, 'a']])

    def test_missing_policy_and_removed_declaration(self):
        result = compare({self.key: {'a': self.sample()}}, {}, {self.key})
        self.assertEqual(result['absent'], [self.key])
        self.assertEqual(result['unexpected'], [[self.key, 'a']])
