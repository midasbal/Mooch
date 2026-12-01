"""Offline tests of tools/leader_coverage.py:  python3 -m unittest discover tools/tests"""
import json
import os
import re
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import leader_coverage as L  # noqa: E402

ME, PM, ROUTER, FRIEND, POSM = ('0x' + c * 40 for c in 'a1fbd')
BASE, TOK, OTHER, BASE2 = ('0x' + c * 40 for c in '2345')
HOOK = '0x' + '9' * 40


def word(v):
    return '%064x' % (v % (1 << 256))


def transfer(token, frm, to, amount=1000):
    return {'address': token, 'topics': [L.TRANSFER, L.padded_address(frm), L.padded_address(to)], 'data': '0x' + word(amount)}


def key(a=BASE, b=TOK, hooks=L.ZERO, fee=3000, spacing=60):
    c0, c1 = sorted([a, b], key=lambda x: int(x, 16))
    return {'c0': c0, 'c1': c1, 'fee': fee, 'spacing': spacing, 'hooks': hooks}


def pid(k):
    return L.pool_id(k['c0'], k['c1'], k['fee'], k['spacing'], k['hooks'])


def swap4(k, a0=-1000, a1=990, liquidity=10**18):
    return {'address': PM, 'topics': [L.V4_SWAP, pid(k), L.padded_address(ROUTER)],
            'data': '0x' + word(a0) + word(a1) + word(1 << 96) + word(liquidity) + word(0) + word(k['fee'])}


def liquidity_log(k):
    return {'address': PM, 'topics': [L.V4_LIQUIDITY, pid(k), L.padded_address(ROUTER)], 'data': '0x' + word(0) * 4}


def venue(topic):
    return {'address': '0x' + 'c' * 40, 'topics': [topic], 'data': '0x'}


def direct(sold, bought, k=None):
    return [transfer(sold, ME, PM), swap4(k or key(sold, bought)), transfer(bought, PM, ME, 990)]


class Case(unittest.TestCase):
    n = 0

    def tx(self, logs, ts=0, sender=ME, value=0, status=1):
        Case.n += 1
        return {'hash': '0x%064x' % Case.n, 'block': ts, 'ts': ts, 'from': sender, 'value': value, 'status': status, 'logs': logs}

    def data(self, txs, days=8, code='0x', pools=None, problems=()):
        known = {pid(k): k for k in ([key(), key(BASE, OTHER), key(TOK, OTHER)] + (pools or []))}
        searched = set(L.pair_pools([BASE], [TOK, OTHER])) | set(known)
        return {'leader': ME, 'pool_manager': PM, 'position_manager': POSM, 'from_block': 0, 'to_block': 1, 'from_ts': 0,
                'to_ts': int(days * 86400), 'code': code, 'txs': txs, 'pools': known, 'problems': list(problems),
                'liquidity_scan': sorted(searched)}

    def one(self, logs, tokens=(TOK,), pools=None, **kw):
        a = L.analyze(self.data([self.tx(logs, **kw)], pools=pools), [BASE], list(tokens))
        return a['rows'][0]['class'], a

    def good_week(self, n=10, gap=3600):
        return [self.tx(direct(BASE, TOK) if i % 2 == 0 else direct(TOK, BASE), ts=i * gap) for i in range(n)]

    def judge(self, txs, tokens=(TOK,), **kw):
        a = L.analyze(self.data(txs, **kw), [BASE], list(tokens))
        return L.verdict(a), a


class Recorded(unittest.TestCase):
    """Real receipts of the testnet leader on 2026-12-01, with the transactions the watcher reported in the soak."""

    def setUp(self):
        with open(os.path.join(HERE, 'fixtures', 'leader_receipts.json')) as f:
            self.data = json.load(f)
        self.a = L.analyze(self.data, self.data['bases'], self.data['tokens'])

    def test_every_swap_the_watcher_detected_is_mirrorable(self):
        classes = {r['hash'].lower(): r['class'] for r in self.a['rows']}
        self.assertEqual(len(self.data['watcher_detected']), 25)
        for h in self.data['watcher_detected']:
            self.assertEqual(classes[h], 'mirrorable', h)

    def test_the_recorded_window(self):
        self.assertEqual((self.a['swaps'], self.a['mirrorable'], self.a['buys'], self.a['sells']), (32, 32, 18, 14))
        self.assertEqual(self.a['missed_exits'], 0)
        self.assertEqual(self.a['sized_trades'], 32)
        self.assertEqual(self.a['account'], 'plain account')

    def test_the_recorded_window_was_searched_for_liquidity(self):
        self.assertEqual(self.a['problems'], [])
        self.assertEqual(self.a['liquidity_in_configured_pairs'], 0)

    def test_a_short_window_is_never_go(self):
        v, reasons = L.verdict(self.a)
        self.assertEqual(v, 'CAUTION')
        self.assertTrue(any('short of 7' in r for r in reasons))


class Classes(Case):
    def test_a_direct_swap_both_ways(self):
        c, a = self.one(direct(BASE, TOK))
        self.assertEqual((c, a['buys'], a['sells']), ('mirrorable', 1, 0))
        c, a = self.one(direct(TOK, BASE))
        self.assertEqual((c, a['sells']), ('mirrorable', 1))

    def test_multi_hop_netted_by_the_pool_manager_counts(self):
        logs = [transfer(BASE, ME, PM), swap4(key(BASE, OTHER)), swap4(key(OTHER, TOK)), transfer(TOK, PM, ME)]
        self.assertEqual(self.one(logs, pools=[key(OTHER, TOK)])[0], 'mirrorable')

    def test_unfollowed_middle_legs_and_dust_do_not_matter(self):
        logs = direct(BASE, TOK) + [transfer(OTHER, FRIEND, ME, 1)]
        self.assertEqual(self.one(logs)[0], 'mirrorable')

    def test_two_followed_legs_on_a_side_are_ambiguous(self):
        logs = direct(BASE, TOK) + [transfer(BASE, ME, PM)]
        self.assertEqual(self.one(logs)[0], 'ambiguous_legs')

    def test_a_refund_of_the_input_is_ambiguous(self):
        logs = [transfer(BASE, ME, PM), swap4(key()), transfer(BASE, PM, ME, 5)]
        self.assertEqual(self.one(logs)[0], 'ambiguous_legs')

    def test_native_leg(self):
        native = key(L.ZERO, TOK)
        logs = [transfer(TOK, ME, PM), swap4(native)]
        self.assertEqual(self.one(logs, pools=[native])[0], 'native_eth_leg')
        logs = [swap4(native), transfer(TOK, PM, ME)]
        self.assertEqual(self.one(logs, pools=[native], value=10)[0], 'native_eth_leg')

    def test_other_venues(self):
        legs = [transfer(TOK, ME, ROUTER), transfer(BASE, ROUTER, ME)]
        self.assertEqual(self.one(legs + [venue(L.V3_SWAP)])[0], 'v2_or_v3_venue')
        self.assertEqual(self.one(legs + [venue(L.V2_SWAP)])[0], 'v2_or_v3_venue')
        self.assertEqual(self.one(legs + [venue(L.V3_SWAP), swap4(key())])[0], 'mixed_venues')
        self.assertEqual(self.one(legs)[0], 'unknown_venue')
        self.assertEqual(self.one(legs + [swap4(key())])[0], 'router_or_custody')

    def test_pairs_the_vault_does_not_take(self):
        self.assertEqual(self.one(direct(TOK, OTHER), tokens=(TOK, OTHER))[0], 'not_a_base_token_pair')
        c, _ = self.one(direct(BASE, OTHER))
        self.assertNotEqual(c, 'mirrorable')
        self.assertEqual(c, 'token_not_followed')

    def test_receiving_through_someone_elses_swap_is_not_the_leaders_swap(self):
        logs = [swap4(key()), transfer(TOK, ROUTER, ME)]
        self.assertEqual(self.one(logs, sender=FRIEND)[0], 'not_a_swap')

    def test_a_failed_transaction_counts_for_nothing(self):
        c, a = self.one(direct(BASE, TOK), status=0)
        self.assertEqual((c, a['swaps']), ('failed', 0))


class Exits(Case):
    def test_moving_a_followed_token_away_is_a_missed_exit(self):
        (v, reasons), a = self.judge(self.good_week() + [self.tx([transfer(TOK, ME, FRIEND)], ts=90000)])
        self.assertEqual(a['missed_exits'], 1)
        self.assertEqual(v, 'CAUTION')
        self.assertTrue(any('missed exits' in r for r in reasons))

    def test_selling_it_on_another_venue_is_a_missed_exit(self):
        logs = [transfer(TOK, ME, ROUTER), transfer(BASE, ROUTER, ME), venue(L.V3_SWAP)]
        self.assertEqual(self.judge(self.good_week() + [self.tx(logs, ts=90000)])[1]['missed_exits'], 1)

    def test_in_a_survey_the_tokens_it_bought_mirrorably_are_watched(self):
        a = L.analyze(self.data([self.tx(direct(BASE, TOK)), self.tx([transfer(TOK, ME, FRIEND)], ts=9)]), [BASE], [])
        self.assertEqual(a['missed_exits'], 1)


class Liquidity(Case):
    def add(self, ts=90000, k=None):
        return self.tx([transfer(BASE, ME, PM), transfer(TOK, ME, PM), liquidity_log(k or key())], ts=ts)

    def test_in_a_configured_pair_is_no_go_even_from_a_short_window(self):
        for days in (8, 0.1):
            (v, reasons), a = self.judge(self.good_week() + [self.add()], days=days)
            self.assertEqual((v, a['liquidity_in_configured_pairs']), ('NO-GO', 1))

    def test_one_that_nets_to_two_legs_is_reported_as_read_as_a_swap(self):
        logs = [transfer(BASE, ME, PM), liquidity_log(key()), transfer(TOK, PM, ME)]
        a = L.analyze(self.data([self.tx(logs)]), [BASE], [TOK])
        self.assertEqual((a['liquidity_read_as_swaps'], a['mirrorable'], a['swaps']), (1, 0, 0))

    def test_in_another_pair_does_not_matter(self):
        k = key(OTHER, BASE2)
        (v, _), a = self.judge(self.good_week() + [self.tx([transfer(OTHER, ME, PM), liquidity_log(k)], ts=90000)], pools=[k])
        self.assertEqual((v, a['liquidity_in_configured_pairs']), ('GO', 0))

    def test_an_unidentified_pool_touching_a_followed_token_is_partial_data(self):
        unknown = key(BASE, TOK, hooks=HOOK, fee=777, spacing=7)
        (v, reasons), a = self.judge(self.good_week() + [self.add(k=unknown)])
        self.assertTrue(a['problems'])
        self.assertEqual(v, 'CAUTION')

    def test_a_pool_of_a_configured_pair_is_recognised_without_the_lookup(self):
        data = self.data([self.add()])
        data['pools'] = {}
        self.assertEqual(L.analyze(data, [BASE], [TOK])['liquidity_in_configured_pairs'], 1)


class Chain:
    """A tiny chain behind the tool's RPC calls: logs are filtered by address and topics as a node filters them."""

    def __init__(self, owners=None, pool_keys=(), fail_liquidity_search=False, fail_owner=False):
        self.txs, self.owners, self.keys = {}, dict(owners or {}), {pid(k)[:52]: k for k in pool_keys}
        self.fail_liquidity_search, self.fail_owner = fail_liquidity_search, fail_owner

    def add(self, sender, logs, block=5):
        h = '0x%064x' % (len(self.txs) + 1)
        self.txs[h] = {'from': sender, 'logs': logs, 'block': block}
        return h

    def __call__(self, method, params):
        if method == 'eth_chainId':
            return hex(1301)
        if method == 'eth_blockNumber':
            return hex(10_000)
        if method == 'eth_getBlockByNumber':
            return {'timestamp': hex(int(params[0], 16))}
        if method == 'eth_getCode':
            return '0x'
        if method == 'eth_getLogs':
            f = params[0]
            if self.fail_liquidity_search and f['topics'][0] == L.V4_LIQUIDITY:
                raise L.RpcError('413')
            lo, hi, out = int(f['fromBlock'], 16), int(f['toBlock'], 16), []
            for h, t in self.txs.items():
                for lg in t['logs']:
                    wanted = f['topics']
                    if not (lo <= t['block'] <= hi) or ('address' in f and lg['address'] != f['address']):
                        continue
                    if all(w is None or (i < len(lg['topics']) and lg['topics'][i] in (w if isinstance(w, list) else [w]))
                           for i, w in enumerate(wanted)):
                        out.append(dict(lg, transactionHash=h, blockNumber=hex(t['block'])))
            return out
        if method == 'eth_getTransactionReceipt':
            t = self.txs[params[0]]
            return {'blockNumber': hex(t['block']), 'status': '0x1', 'logs': t['logs']}
        if method == 'eth_getTransactionByHash':
            return {'from': self.txs[params[0]]['from'], 'value': '0x0'}
        if method == 'eth_call':
            data = params[0]['data']
            if data.startswith('0x6352211e'):
                if self.fail_owner:
                    raise L.RpcError('timeout')
                token = int(data[10:], 16)
                if token not in self.owners:
                    raise L.RpcRevert('execution reverted: NOT_MINTED')
                return '0x' + word(int(self.owners[token], 16))
            k = self.keys.get('0x' + data[10:60])
            if k is None:
                return '0x' + word(0) * 5
            return '0x' + ''.join(word(v) for v in (int(k['c0'], 16), int(k['c1'], 16), k['fee'], k['spacing'], int(k['hooks'], 16)))
        raise AssertionError(method)


def modify(k, delta, caller=POSM, position=7):
    return {'address': PM, 'topics': [L.V4_LIQUIDITY, pid(k), L.padded_address(caller)],
            'data': '0x' + word(-60) + word(60) + word(delta) + word(position)}


def nft(frm, to, position=7):
    return {'address': POSM, 'topics': [L.TRANSFER, L.padded_address(frm), L.padded_address(to), '0x' + word(position)], 'data': '0x'}


class LiquidityIsNoGo(unittest.TestCase):
    """Fetched from a chain, analysed, judged: the leader adding or removing liquidity in a configured pair is NO-GO."""

    NET = dict(L.NETWORKS['unichain-sepolia'], pool_manager=PM, position_manager=POSM)
    ZERO_ADDRESS = L.ZERO

    def run_tool(self, chain, base=BASE, tok=TOK, **kw):
        data = L.fetch(chain, self.NET, ME, 1, 900, kw.pop('max_txs', 100), workers=2, bases=[base], tokens=[tok], **kw)
        a = L.analyze(data, [base], [tok])
        return L.verdict(a)[0], a

    def assert_no_go(self, chain, **kw):
        v, a = self.run_tool(chain, **kw)
        self.assertEqual((v, a['liquidity_in_configured_pairs'] >= 1), ('NO-GO', True), a['counts'])
        return a

    def cases(self, base, tok):
        """(name, who sends, logs, current owners). `delta` is the signed liquidity change."""
        k = key(base, tok)
        both = lambda frm, to: [transfer(base, frm, to), transfer(tok, frm, to)]
        add, remove = 5, -5
        return [
            ('add through the PositionManager', ME, both(ME, PM) + [nft(L.ZERO, ME), modify(k, add)], {7: ME}),
            ('add of one side only', ME, [transfer(tok, ME, PM), modify(k, add)], {7: ME}),
            ('add through a router, no position token', ME, both(ME, PM) + [modify(k, add, ROUTER, 0)], {}),
            ('add sent by a relayer, paid from the leader', FRIEND, both(ME, PM) + [modify(k, add)], {7: ME}),
            ('remove, paid straight to the leader', ME, [modify(k, remove)] + both(PM, ME), {7: ME}),
            ('remove, relayed, paid straight to the leader', FRIEND, [modify(k, remove)] + both(PM, ME), {7: ME}),
            ('remove, relayed, paid to the leader through a router', FRIEND,
             [modify(k, remove)] + both(PM, ROUTER) + both(ROUTER, ME), {7: ME}),
            ('remove, proceeds to another address: nothing of the leader moves', ME,
             [modify(k, remove)] + both(PM, FRIEND), {7: ME}),
            ('remove through a router, proceeds elsewhere', ME, [modify(k, remove, ROUTER, 0)] + both(PM, FRIEND), {}),
            ('remove, relayed, proceeds elsewhere, the position is the leader\'s', FRIEND,
             [modify(k, remove)] + both(PM, FRIEND), {7: ME}),
            ('burn, proceeds elsewhere, the position gone afterwards', ME,
             [modify(k, remove), nft(ME, L.ZERO)] + both(PM, FRIEND), {}),
            ('burn, relayed, proceeds elsewhere', FRIEND, [modify(k, remove), nft(ME, L.ZERO)] + both(PM, FRIEND), {}),
            ('fee collection: a change of zero', ME, [modify(k, 0)] + both(PM, ME), {7: ME}),
        ]

    def test_every_way_of_adding_or_removing(self):
        for base, tok in ((BASE, TOK), (TOK, BASE)):  # the base as currency0 and as currency1
            for name, sender, logs, owners in self.cases(base, tok):
                with self.subTest(name=name, base=base[:4]):
                    chain = Chain(owners=owners)
                    chain.add(sender, logs)
                    self.assert_no_go(chain, base=base, tok=tok)

    def test_a_hooked_pool_of_the_pair_once_seen_is_searched(self):
        hooked = key(hooks=HOOK, fee=777, spacing=7)
        chain = Chain(owners={7: ME}, pool_keys=[hooked])
        chain.add(ME, [transfer(BASE, ME, PM), swap4(hooked), transfer(TOK, PM, ME)], block=4)  # how the pool is seen
        chain.add(ME, [modify(hooked, -5), transfer(BASE, PM, FRIEND)], block=6)  # moves nothing of the leader's
        self.assert_no_go(chain)

    def test_max_txs_cannot_cut_the_evidence(self):
        chain = Chain(owners={7: ME})
        chain.add(ME, [transfer(BASE, ME, PM), modify(key(), 5)], block=2)
        for i in range(6):
            chain.add(ME, direct(BASE, TOK), block=10 + i)
        a = self.assert_no_go(chain, max_txs=2)
        self.assertTrue(any('--max-txs' in p for p in a['problems']))

    def test_a_strangers_liquidity_in_the_pool_does_not_count(self):
        chain = Chain(owners={7: FRIEND})
        chain.add(FRIEND, [transfer(BASE, FRIEND, PM), modify(key(), 5)])
        chain.add(FRIEND, [modify(key(), -5, ROUTER, 0), transfer(BASE, PM, FRIEND)])
        chain.add(ME, direct(BASE, TOK))
        v, a = self.run_tool(chain)
        self.assertEqual((a['liquidity_in_configured_pairs'], a['problems'], a['mirrorable']), (0, [], 1))
        self.assertEqual(v, 'CAUTION')  # a short window, nothing else

    def test_another_pair_does_not_count(self):
        other = key(OTHER, BASE2)
        chain = Chain(owners={7: ME}, pool_keys=[other])
        chain.add(ME, [transfer(OTHER, ME, PM), modify(other, 5)])
        self.assertEqual(self.run_tool(chain)[1]['liquidity_in_configured_pairs'], 0)

    # ---------------------------------------------------------------- what cannot be decided is never GO

    def assert_partial(self, chain, **kw):
        v, a = self.run_tool(chain, **kw)
        self.assertTrue(a['problems'])
        self.assertNotEqual(v, 'GO')
        return a

    def test_a_failed_search_is_partial_data(self):
        a = self.assert_partial(Chain(fail_liquidity_search=True))
        self.assertTrue(any('liquidity queries failed' in p for p in a['problems']))

    def test_an_owner_that_cannot_be_read_is_partial_data(self):
        chain = Chain(owners={7: ME}, fail_owner=True)
        chain.add(FRIEND, [modify(key(), -5)])
        self.assertTrue(any('could not be attributed' in p for p in self.assert_partial(chain)['problems']))

    def test_too_many_operations_is_partial_data(self):
        chain = Chain(owners={7: FRIEND})
        for i in range(4):
            chain.add(FRIEND, [modify(key(), 5)], block=10 + i)
        self.assert_partial(chain, max_liquidity_events=3)

    def test_a_router_call_that_pays_the_leader_and_cannot_be_tied_to_it_is_partial_data(self):
        chain = Chain()
        chain.add(FRIEND, [modify(key(), -5, ROUTER, 0), transfer(BASE, PM, FRIEND), transfer(BASE, ROUTER, ME)])
        a = self.assert_partial(chain)
        self.assertTrue(any('neither be tied to the leader nor ruled out' in p for p in a['problems']))

    def test_saved_data_without_the_search_is_partial(self):
        chain = Chain()
        data = L.fetch(chain, self.NET, ME, 1, 900, 100, workers=1)  # fetched with no pairs: nothing was searched
        a = L.analyze(data, [BASE], [TOK])
        self.assertTrue(any('not every pool' in p for p in a['problems']))
        del data['liquidity_scan']  # a file saved before the search existed
        self.assertTrue(L.analyze(data, [BASE], [TOK])['problems'])

    def test_no_go_holds_however_partial_the_rest_is(self):
        chain = Chain(owners={7: ME}, fail_owner=True)
        chain.add(ME, [transfer(BASE, ME, PM), modify(key(), 5)])
        chain.add(FRIEND, [modify(key(), -5)], block=6)  # cannot be attributed
        a = self.assert_no_go(chain)
        self.assertTrue(a['problems'])


class Verdicts(Case):
    def test_go_needs_a_complete_week(self):
        (v, _), a = self.judge(self.good_week())
        self.assertEqual((v, a['mirrorable']), ('GO', 10))
        for kw in ({'days': 6.9}, {'problems': ['1 log query failed']}):
            (v, _), _ = self.judge(self.good_week(), **kw)
            self.assertEqual(v, 'CAUTION', kw)

    def test_no_go_never_comes_from_rates_in_partial_data(self):
        for kw in ({'days': 0.5}, {'problems': ['truncated']}):
            self.assertEqual(self.judge(self.good_week(n=2), **kw)[0][0], 'CAUTION')
            self.assertEqual(self.judge(self.good_week(n=20, gap=10), **kw)[0][0], 'CAUTION')

    def test_too_few_in_a_complete_week_is_no_go(self):
        self.assertEqual(self.judge(self.good_week(n=7), days=7)[0][0], 'NO-GO')
        self.assertEqual(self.judge(self.good_week(n=8), days=7)[0][0], 'GO')
        self.assertEqual(self.judge(self.good_week(n=15), days=14)[0][0], 'NO-GO')  # 7.5 per week

    def test_shares(self):
        other = lambda i: self.tx([transfer(OTHER, ME, ROUTER), transfer(BASE2, ROUTER, ME), venue(L.V3_SWAP)], ts=100000 + i * 4000)
        self.assertEqual(self.judge(self.good_week() + [other(i) for i in range(2)])[0][0], 'GO')  # 83%
        self.assertEqual(self.judge(self.good_week() + [other(i) for i in range(3)])[0][0], 'CAUTION')  # 77%
        self.assertEqual(self.judge(self.good_week() + [other(i) for i in range(31)])[0][0], 'NO-GO')  # 24%

    def test_bot_cadence_in_a_complete_week_is_no_go(self):
        self.assertEqual(self.judge(self.good_week(n=10, gap=119))[0][0], 'NO-GO')
        self.assertEqual(self.judge(self.good_week(n=10, gap=120))[0][0], 'GO')

    def test_accounts(self):
        self.assertEqual(self.judge(self.good_week(), code='0x6001')[0][0], 'NO-GO')
        self.assertEqual(self.judge(self.good_week(), code='0xef0100' + 'ab' * 20)[0][0], 'GO')

    def test_survey_hooks_and_size(self):
        self.assertEqual(self.judge(self.good_week(), tokens=())[0][0], 'CAUTION')
        hooked = key(BASE, TOK, hooks=HOOK)
        txs = self.good_week() + [self.tx(direct(BASE, TOK, hooked), ts=90000)]
        (v, reasons), a = self.judge(txs, pools=[hooked])
        self.assertEqual((v, a['hooked']), ('CAUTION', 1))
        thin = [self.tx([transfer(BASE, ME, PM), swap4(key(), a0=-1000, a1=-1000, liquidity=50000), transfer(TOK, PM, ME)], ts=i * 4000)
                for i in range(10)]
        (v, reasons), a = self.judge(thin)
        self.assertAlmostEqual(a['median_trade_size'], 0.02)
        self.assertEqual(v, 'CAUTION')


class Fetching(unittest.TestCase):
    NET = dict(L.NETWORKS['unichain-sepolia'])

    def rpc(self, fail=(), hashes=0):
        def call(method, params):
            if method in fail:
                raise L.RpcError(method + ' failed')
            if method == 'eth_chainId':
                return hex(1301)
            if method == 'eth_blockNumber':
                return hex(10_000)
            if method == 'eth_getBlockByNumber':
                return {'timestamp': params[0]}
            if method == 'eth_getCode':
                return '0x'
            if method == 'eth_getLogs':
                self.assertLessEqual(int(params[0]['toBlock'], 16) - int(params[0]['fromBlock'], 16), L.LOG_CHUNK - 1)
                return [{'transactionHash': '0x%02x' % i, 'blockNumber': hex(5), 'topics': [L.TRANSFER, 'a', 'b']} for i in range(hashes)]
            if method == 'eth_getTransactionReceipt':
                return {'blockNumber': hex(5), 'status': '0x1', 'logs': []}
            if method == 'eth_getTransactionByHash':
                return {'from': ME, 'value': '0x0'}
            raise AssertionError(method)
        return call

    def fetch(self, rpc, max_txs=100, to=5000):
        return L.fetch(rpc, self.NET, ME, 1, to, max_txs, workers=2)

    def test_complete(self):
        d = self.fetch(self.rpc(hashes=3))
        self.assertEqual((d['problems'], len(d['txs'])), ([], 3))

    def test_every_gap_is_recorded_as_a_problem(self):
        for rpc, kw in ((self.rpc(fail=('eth_getLogs',)), {}), (self.rpc(fail=('eth_getTransactionReceipt',), hashes=2), {}),
                        (self.rpc(hashes=5), {'max_txs': 2}), (self.rpc(), {'to': 20_000})):
            self.assertTrue(self.fetch(rpc, **kw)['problems'])


class Parity(unittest.TestCase):
    def test_keccak(self):
        self.assertEqual(L.keccak256(b'').hex(), 'c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470')
        self.assertEqual(L.TRANSFER, '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef')
        self.assertEqual(L.keccak256(b'ownerOf(uint256)').hex()[:8], '6352211e')
        self.assertEqual(L.V4_SWAP, '0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f')

    def test_pool_id_of_the_deployed_leader_pool(self):
        got = L.pool_id('0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213', '0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2', 3000, 60)
        self.assertEqual(got, '0xc39fd0d143c229075897b333560531f3c9d8b7619bf4c0975a43cc3d509e518a')

    def test_the_readme_states_the_same_thresholds(self):
        with open(os.path.join(HERE, '..', '..', 'README.md')) as f:
            section = f.read().split('## Choosing a leader')[1].split('## Layout')[0]
        for phrase in ('a window shorter than %d days' % L.MIN_WINDOW_DAYS,
                       'fewer than **%d** mirrorable swaps per %d days' % (L.MIN_MIRRORABLE_PER_7_DAYS, L.MIN_WINDOW_DAYS),
                       'less than **%d%%** of its swaps' % round(100 * L.NO_GO_SHARE),
                       'at least %d swaps with a median gap under **%d** seconds' % (L.BOT_MIN_SWAPS, L.BOT_MEDIAN_GAP_SECONDS),
                       'less than **%d%%** of its swaps' % round(100 * L.CAUTION_SHARE),
                       'more than **%d%%** of the base side' % round(100 * L.CAUTION_TRADE_SIZE)):
            self.assertIn(phrase, section)
        self.assertTrue(re.search(r'never says GO on partial data', section))


if __name__ == '__main__':
    unittest.main()
