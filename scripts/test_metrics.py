import unittest
from benchmark_windows import summarize
from profile_android import battery_values

class MetricsTests(unittest.TestCase):
    def test_percentiles_keep_actual_samples(self):
        result = summarize([{'time': 10}, {'time': 20}, {'time': 40}])['time']
        self.assertEqual(result, {'samples': [10, 20, 40], 'p50': 20, 'p95': 40})
    def test_invalid_metrics_rejected(self):
        for value in [-1, float('nan'), float('inf')]:
            with self.assertRaises(ValueError):
                summarize([{'time': value}])
    def test_battery_counter_units_and_missing_fields(self):
        self.assertEqual(battery_values('  level: 80\n  Charge counter: 1234000\n  temperature: 310\n'), {'level': 80, 'Charge counter': 1234000, 'temperature': 310})
        self.assertEqual(battery_values('unsupported'), {})
