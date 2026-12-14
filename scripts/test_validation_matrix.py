import unittest
from validate_matrix import test_count

class MatrixTests(unittest.TestCase):
    def test_no_tests_is_not_coverage(self):
        self.assertEqual(test_count('ok no test files', 'go'), 0)
        self.assertEqual(test_count('{"Action":"pass","Package":"core"}', 'go'), 0)
    def test_count_only_successful_executed_cases(self):
        self.assertEqual(test_count('{"Action":"pass","Test":"Recovery"}', 'go'), 1)
        self.assertEqual(test_count('{"type":"testDone","result":"success","skipped":true}', 'flutter'), 0)
        self.assertEqual(test_count('{"type":"testDone","result":"success","skipped":false}', 'flutter'), 1)

    def test_hidden_loader_events_are_not_test_cases(self):
        self.assertEqual(test_count('{"type":"testDone","result":"success","hidden":true}', 'flutter'), 0)
