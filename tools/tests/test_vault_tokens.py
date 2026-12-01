"""Offline tests of tools/vault_tokens.py: the whole range or nothing."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import vault_tokens as V  # noqa: E402
import leader_coverage as L  # noqa: E402

A, B = '0x' + 'aa' * 20, '0x' + 'bb' * 20


class Scan(unittest.TestCase):
    def rpc(self, hits, fail_from=None):
        self.asked = []

        def call(method, params):
            lo, hi = int(params[0]['fromBlock'], 16), int(params[0]['toBlock'], 16)
            self.asked.append((lo, hi))
            if fail_from is not None and lo >= fail_from:
                raise L.RpcError('413')
            return [{'topics': [V.TOKEN_CONFIGURED, '0x' + '0' * 24 + t[2:]]} for b, t in hits if lo <= b <= hi]
        return call

    def test_every_block_once_in_chunks_the_rpc_accepts(self):
        got = V.scan(self.rpc([(1000, B), (1999, A), (1400, B)]), '0xv', 1000, 1999)
        self.assertEqual(got, [A, B])
        self.assertEqual(sorted(self.asked), [(1000, 1199), (1200, 1399), (1400, 1599), (1600, 1799), (1800, 1999)])
        self.assertTrue(all(hi - lo < 200 for lo, hi in self.asked))

    def test_a_failed_chunk_returns_nothing(self):
        with self.assertRaises(L.RpcError):
            V.scan(self.rpc([(10, A)], fail_from=600), '0xv', 0, 999)
        with self.assertRaises(L.RpcError):
            V.scan(self.rpc([]), '0xv', 5, 4)

    def test_the_encoding_is_an_abi_address_array(self):
        self.assertEqual(V.encode([]), '0x' + '%064x' % 32 + '%064x' % 0)
        self.assertEqual(V.encode([A]), '0x' + '%064x' % 32 + '%064x' % 1 + '0' * 24 + 'aa' * 20)

    def test_the_event_is_the_vaults(self):
        with open(os.path.join(os.path.dirname(__file__), '..', '..', 'src', 'MoochVault.sol')) as f:
            source = f.read()
        declared = source.split('event TokenConfigured(')[1].split(');')[0]
        types = ','.join(part.split()[0] for part in declared.split(','))
        self.assertEqual(L.topic('TokenConfigured(%s)' % types), V.TOKEN_CONFIGURED)


if __name__ == '__main__':
    unittest.main()
