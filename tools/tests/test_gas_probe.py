"""Offline tests of tools/gas_probe.py's reading of the probe and its verdict."""
import os
import re
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import gas_probe as G  # noqa: E402
import leader_coverage as L  # noqa: E402  (its keccak)


def line(case, group='deployed', fits=1, given=612700, needed=400000, result='whole'):
    return '  PROBE|%s|%s|%d|%d|%d|200000|1|%s' % (group, case, fits, given, needed, result)


def report(group='deployed', skip=(), **over):
    lines = [line(c, group, **(over if c == 'first_buy' else {})) for c in G.CASES if c not in skip]
    return '\n'.join(['Logs:', '  PROBEPOOL|%s|0xabc|existing|deep' % group] + lines + ['  PROBEDONE|%s|6' % group])


def judge(output, candidate=False, rc=0):
    cases, _, done = G.parse(output)
    return G.evaluate(cases, done, candidate, rc)


class Verdict(unittest.TestCase):
    def test_only_a_complete_pass_is_zero(self):
        self.assertEqual(judge(report()), (0, []))
        self.assertEqual(judge(report() + '\n' + report('candidate'), candidate=True)[0], 0)

    def test_a_case_over_budget_is_one(self):
        code, reasons = judge(report(fits=0, needed=700000, result='skipped, reason 17'), rc=1)
        self.assertEqual(code, 1)
        self.assertIn('CapacityExceeded', reasons[0])

    def test_a_need_above_what_is_handed_over_is_one_whatever_the_flag_says(self):
        self.assertEqual(judge(report(fits=1, needed=612701))[0], 1)
        self.assertEqual(judge(report(fits=1, needed=612700))[0], 0)
        self.assertEqual(judge(report(fits=1, needed=0))[0], 1)

    def test_anything_missing_or_unexplained_is_two(self):
        self.assertEqual(judge('')[0], 2)
        self.assertEqual(judge('compiler error', rc=1)[0], 2)
        self.assertEqual(judge(report(skip=('steady_buy',)))[0], 2)
        self.assertEqual(judge(report().replace('PROBEDONE|deployed|6', ''))[0], 2)
        self.assertEqual(judge(report(), candidate=True)[0], 2)  # the candidate was asked for and not run
        self.assertEqual(judge(report(), rc=1)[0], 2)

    def test_over_budget_wins_over_incomplete(self):
        self.assertEqual(judge(report(fits=0), candidate=True, rc=1)[0], 1)


class Parity(unittest.TestCase):
    def source(self, *path):
        with open(os.path.join(HERE, '..', '..', *path)) as f:
            return f.read()

    def test_the_getter_selectors(self):
        for name, selector in G.GETTERS.items():
            self.assertEqual('0x' + L.keccak256((name + '()').encode()).hex()[:8], selector)

    def test_the_skip_reasons_are_the_vaults(self):
        body = self.source('src', 'MoochVault.sol').split('enum SkipReason {')[1].split('\n    }')[0]
        names = re.findall(r'^\s*([A-Z]\w+)\b', re.sub(r'//.*', '', body), re.M)
        self.assertEqual(names, G.SKIP_REASONS)

    def test_the_cases_are_the_probes(self):
        probe = self.source('test', 'probe', 'MoochGasProbe.t.sol')
        self.assertEqual(re.findall(r'_case\("(\w+)"', probe), G.CASES)


if __name__ == '__main__':
    unittest.main()
