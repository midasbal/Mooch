#!/usr/bin/env python3
"""Leader coverage: how much of a wallet's trading Mooch could mirror, and a GO, CAUTION or NO-GO verdict.

The rule is the README's "Choosing a leader" section; keep the two in step (tools/tests checks the thresholds).
Read only. Standard library only. It never reads .env or a key.

  leader_coverage.py --network unichain-sepolia --leader 0x.. --base 0x.. --token 0x.. --hours 3
  leader_coverage.py --network unichain --leader 0x.. --days 7                    (survey: no pairs given, never GO)
  leader_coverage.py --load saved.json                                           (offline, from --save)

Which transactions: every one in the window with an ERC20 Transfer from or to the leader, or a transfer of one of the
leader's PositionManager positions (two eth_getLogs queries per chunk). With configured pairs, a third query per chunk
reads every ModifyLiquidity in those pairs' pools, and keeps the leader's: sent by the leader, or on a PositionManager
position the leader owns. That finds a removal that moves nothing of the leader's. Any other transaction that moves no
ERC20 of the leader's is invisible here, as it is to Mooch.

Exit code: 0 GO, 1 CAUTION, 2 NO-GO, 3 the tool could not run.
"""
import argparse
import concurrent.futures as futures
import json
import statistics
import sys
import time
import urllib.error
import urllib.request

# ------------------------------------------------------------------ the rule's thresholds (README, "The verdict")
MIN_WINDOW_DAYS = 7
MIN_MIRRORABLE_PER_7_DAYS = 8
NO_GO_SHARE = 0.25
CAUTION_SHARE = 0.80
BOT_MIN_SWAPS = 8
BOT_MEDIAN_GAP_SECONDS = 120
CAUTION_TRADE_SIZE = 0.01  # median trade as a share of the base side of the origin pool's active liquidity

NETWORKS = {
    'unichain-sepolia': {
        'chain_id': 1301, 'rpc': 'https://sepolia.unichain.org',
        'pool_manager': '0x00b036b58a818b1bc34d502d3fe730db729e62ac',
        'position_manager': '0xf969aee60879c54baaed9f3ed26147db216fd664', 'default_bases': [],
    },
    'unichain': {
        'chain_id': 130, 'rpc': 'https://mainnet.unichain.org',
        'pool_manager': '0x1f98400000000000000000000000000000000004',
        'position_manager': '0x4529a01c7a0410167c5740c487a8de60232617bf',
        'default_bases': ['0x4200000000000000000000000000000000000006',  # WETH
                          '0x078d782b760474a361dda0af3839290b0ef57ad6',  # USDC
                          '0x9151434b16b9763660705744891fa906f660ecc5'],  # USDT0
    },
}
LOG_CHUNK = 1000  # both public Unichain RPCs refuse a wider eth_getLogs range
ZERO = '0x' + '0' * 40
STANDARD_TIERS = [(100, 1), (500, 10), (3000, 60), (10000, 200), (3000, 1000)]


# ------------------------------------------------------------------ keccak-256 (hashlib has only the NIST SHA-3)
def keccak256(data):
    rc = [0x0000000000000001, 0x0000000000008082, 0x800000000000808a, 0x8000000080008000, 0x000000000000808b,
          0x0000000080000001, 0x8000000080008081, 0x8000000000008009, 0x000000000000008a, 0x0000000000000088,
          0x0000000080008009, 0x000000008000000a, 0x000000008000808b, 0x800000000000008b, 0x8000000000008089,
          0x8000000000008003, 0x8000000000008002, 0x8000000000000080, 0x000000000000800a, 0x800000008000000a,
          0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008]
    rot = [[0, 36, 3, 41, 18], [1, 44, 10, 45, 2], [62, 6, 43, 15, 61], [28, 55, 25, 21, 56], [27, 20, 39, 8, 14]]
    mask = (1 << 64) - 1

    def rol(v, n):
        return ((v << n) | (v >> (64 - n))) & mask if n else v

    rate = 136
    padded = bytearray(data) + bytearray(rate - len(data) % rate)
    padded[len(data)] ^= 0x01
    padded[-1] ^= 0x80
    a = [[0] * 5 for _ in range(5)]
    for off in range(0, len(padded), rate):
        for i in range(rate // 8):
            a[i % 5][i // 5] ^= int.from_bytes(padded[off + 8 * i:off + 8 * i + 8], 'little')
        for r in rc:
            c = [a[x][0] ^ a[x][1] ^ a[x][2] ^ a[x][3] ^ a[x][4] for x in range(5)]
            dd = [c[(x - 1) % 5] ^ rol(c[(x + 1) % 5], 1) for x in range(5)]
            a = [[a[x][y] ^ dd[x] for y in range(5)] for x in range(5)]
            b = [[0] * 5 for _ in range(5)]
            for x in range(5):
                for y in range(5):
                    b[y][(2 * x + 3 * y) % 5] = rol(a[x][y], rot[x][y])
            a = [[b[x][y] ^ (~b[(x + 1) % 5][y] & b[(x + 2) % 5][y]) for y in range(5)] for x in range(5)]
            a[0][0] ^= r
    return b''.join(a[i % 5][i // 5].to_bytes(8, 'little') for i in range(4))


def topic(signature):
    return '0x' + keccak256(signature.encode()).hex()


TRANSFER = topic('Transfer(address,address,uint256)')
V4_SWAP = topic('Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)')
V4_LIQUIDITY = topic('ModifyLiquidity(bytes32,address,int24,int24,int256,bytes32)')
V3_SWAP = topic('Swap(address,address,int256,int256,uint160,uint128,int24)')
V2_SWAP = topic('Swap(address,uint256,uint256,uint256,uint256,address)')


def pool_id(c0, c1, fee, spacing, hooks=ZERO):
    words = [int(c0, 16), int(c1, 16), fee, spacing, int(hooks, 16)]
    return '0x' + keccak256(b''.join(w.to_bytes(32, 'big') for w in words)).hex()


def pair_pools(bases, tokens):
    """The hookless pools of every configured pair at the usual fee tiers, by id."""
    pools = {}
    for b in bases:
        for t in tokens:
            c0, c1 = sorted([b.lower(), t.lower()], key=lambda a: int(a, 16))
            for fee, spacing in STANDARD_TIERS:
                pools[pool_id(c0, c1, fee, spacing)] = {'c0': c0, 'c1': c1, 'fee': fee, 'spacing': spacing, 'hooks': ZERO}
    return pools


def is_configured_pair(key, bases, tokens):
    both = {key['c0'].lower(), key['c1'].lower()}
    return len(both) == 2 and len(both & set(bases)) == 1 and len(both & set(tokens)) == 1


# ------------------------------------------------------------------ fetching
class RpcError(Exception):
    pass


class RpcRevert(RpcError):
    """The node ran the call and it reverted: an answer, so not retried."""


class Rpc:
    def __init__(self, url, tries=6):
        self.url, self.tries = url, tries

    def __call__(self, method, params):
        last = None
        for attempt in range(self.tries):
            try:
                req = urllib.request.Request(
                    self.url, data=json.dumps({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}).encode(),
                    headers={'content-type': 'application/json', 'user-agent': 'mooch-tools'})
                with urllib.request.urlopen(req, timeout=40) as resp:
                    answer = json.load(resp)
                if 'error' in answer:
                    if method == 'eth_call' and 'revert' in str(answer['error']).lower():
                        raise RpcRevert(str(answer['error'])[:160])
                    raise RpcError(str(answer['error'])[:160])
                return answer['result']
            except RpcRevert:
                raise
            except (RpcError, urllib.error.URLError, OSError, ValueError) as e:
                last = e
                time.sleep(min(1 + 2 * attempt, 10))
        raise RpcError('%s failed after %d tries: %s' % (method, self.tries, str(last)[:160]))


def padded_address(a):
    return '0x' + '0' * 24 + a[2:].lower()


def block_time(rpc, n):
    b = rpc('eth_getBlockByNumber', [hex(n), False])
    if not b:
        raise RpcError('block %d is not available' % n)
    return int(b['timestamp'], 16)


def position_owner(rpc, net, token_id):
    """The owner of a PositionManager position now, or None if it no longer exists. Raises RpcError if it cannot be read."""
    try:
        raw = rpc('eth_call', [{'to': net['position_manager'], 'data': '0x6352211e' + '%064x' % token_id}, 'latest'])
    except RpcRevert:
        return None
    return '0x' + raw[-40:].lower() if len(raw) >= 66 else None


def leader_liquidity(rpc, net, leader, ids, from_block, to_block, position_ids, max_events, workers, progress):
    """The leader's liquidity operations in the pools `ids`: ({tx hash: (block, [pool ids])}, problems).

    A ModifyLiquidity log is the leader's if the leader sent the transaction, or if it is a PositionManager position (the
    log's salt is the position's id) that the leader owns now or transferred, minted or burned inside the window."""
    me, problems = leader.lower(), []
    if not ids:
        return {}, problems
    queries = [(start, min(start + LOG_CHUNK - 1, to_block)) for start in range(from_block, to_block + 1, LOG_CHUNK)]

    def logs_of(q):
        try:
            return rpc('eth_getLogs', [{'address': net['pool_manager'], 'fromBlock': hex(q[0]), 'toBlock': hex(q[1]),
                                        'topics': [V4_LIQUIDITY, sorted(ids)]}]), None
        except RpcError as e:
            return None, str(e)

    events, failed = [], []
    with futures.ThreadPoolExecutor(workers) as pool:
        for logs, err in pool.map(logs_of, queries):
            if err:
                failed.append(err)
                continue
            for lg in logs:
                sender = '0x' + lg['topics'][2][-40:].lower()
                events.append((int(lg['blockNumber'], 16), lg['transactionHash'], lg['topics'][1], sender,
                               int(lg['data'][2 + 64 * 3:2 + 64 * 4], 16)))
    if failed:
        problems.append('%d of %d liquidity queries failed (%s)' % (len(failed), len(queries), failed[0][:160]))
    events.sort()
    if len(events) > max_events:
        problems.append('the configured pools have %d liquidity operations; only the latest %d were checked (--max-liquidity-events)'
                        % (len(events), max_events))
        events = events[-max_events:]
    if events:
        progress('  %d liquidity operations in the configured pools to attribute' % len(events))
    senders, owners, found = {}, {}, {}
    for block, h, pid, sender, salt in events:
        try:
            if h not in senders:
                t = rpc('eth_getTransactionByHash', [h])
                if not t:
                    raise RpcError('no transaction')
                senders[h] = t['from'].lower()
            mine = senders[h] == me
            if not mine and sender == net['position_manager']:
                if salt in position_ids:
                    mine = True
                else:
                    if salt not in owners:
                        owners[salt] = position_owner(rpc, net, salt)
                    mine = owners[salt] == me
        except RpcError as e:
            problems.append('a liquidity operation could not be attributed (%s: %s)' % (h, str(e)[:120]))
            continue
        if mine:
            entry = found.setdefault(h, (block, []))
            if pid not in entry[1]:
                entry[1].append(pid)
    return found, problems


def fetch(rpc, net, leader, from_block, to_block, max_txs, workers=4, progress=lambda m: None, bases=(), tokens=(),
          max_liquidity_events=5000):
    """Everything the analysis needs, as plain JSON. Anything that could not be fetched is listed in `problems`."""
    bases, tokens = [b.lower() for b in bases], [t.lower() for t in tokens]
    problems = []
    chain = int(rpc('eth_chainId', []), 16)
    if chain != net['chain_id']:
        raise RpcError('this RPC is chain %d, not %d' % (chain, net['chain_id']))
    head = int(rpc('eth_blockNumber', []), 16)
    if to_block > head:
        problems.append('the window ends at block %d, beyond the head %d' % (to_block, head))
        to_block = head
    data = {'leader': leader.lower(), 'chain_id': chain, 'pool_manager': net['pool_manager'],
            'position_manager': net['position_manager'],
            'from_block': from_block, 'to_block': to_block,
            'from_ts': block_time(rpc, from_block), 'to_ts': block_time(rpc, to_block),
            'code': rpc('eth_getCode', [leader, 'latest']), 'txs': [], 'pools': {}, 'problems': problems,
            'liquidity_scan': []}
    me = padded_address(leader)
    queries = [(start, min(start + LOG_CHUNK - 1, to_block), topics)
               for start in range(from_block, to_block + 1, LOG_CHUNK)
               for topics in ([TRANSFER, me], [TRANSFER, None, me])]
    found, position_ids = {}, set()

    def logs_of(q):
        start, end, topics = q
        try:
            return q, rpc('eth_getLogs', [{'fromBlock': hex(start), 'toBlock': hex(end), 'topics': topics}]), None
        except RpcError as e:
            return q, None, str(e)

    failed = []
    with futures.ThreadPoolExecutor(workers) as pool:
        for i, (q, logs, err) in enumerate(pool.map(logs_of, queries)):
            if err:
                failed.append((q[0], q[1], err))
                continue
            for lg in logs:
                if len(lg['topics']) == 3:  # ERC20; an ERC721 transfer has four topics
                    found[lg['transactionHash']] = int(lg['blockNumber'], 16)
                elif len(lg['topics']) == 4 and lg['address'].lower() == net['position_manager']:
                    found[lg['transactionHash']] = int(lg['blockNumber'], 16)  # a position minted, moved or burned
                    position_ids.add(int(lg['topics'][3], 16))
            if i and i % 200 == 0:
                progress('  %d of %d log queries, %d transactions so far' % (i, len(queries), len(found)))
    if failed:
        problems.append('%d of %d log queries failed (first: blocks %d to %d: %s)'
                        % (len(failed), len(queries), failed[0][0], failed[0][1], failed[0][2]))
    ours, searched, complete = {}, set(), True

    def search(ids):
        nonlocal complete
        got, trouble = leader_liquidity(rpc, net, leader, ids, from_block, to_block, position_ids, max_liquidity_events,
                                        workers, progress)
        for h, (block, pids) in got.items():
            ours.setdefault(h, (block, []))[1].extend(p for p in pids if p not in ours.get(h, (0, []))[1])
        problems.extend(trouble)
        searched.update(ids)
        complete = complete and not trouble

    search(set(pair_pools(bases, tokens)))
    ordered = sorted(found, key=lambda h: (found[h], h))
    if len(ordered) > max_txs:
        problems.append('the window has %d transactions; only the latest %d were read (--max-txs)' % (len(ordered), max_txs))
        ordered = ordered[-max_txs:]
    times = {}

    def one(h):
        try:
            r = rpc('eth_getTransactionReceipt', [h])
            t = rpc('eth_getTransactionByHash', [h])
            if not r or not t:
                raise RpcError('no receipt or transaction')
            block = int(r['blockNumber'], 16)
            if block not in times:
                times[block] = block_time(rpc, block)
            return {'hash': h, 'block': block, 'ts': times[block], 'from': t['from'].lower(), 'value': int(t['value'], 16),
                    'status': int(r['status'], 16),
                    'logs': [{'address': x['address'].lower(), 'topics': x['topics'], 'data': x['data']} for x in r['logs']]}, None
        except RpcError as e:
            return None, '%s: %s' % (h, e)

    def read(hashes):
        unread = []
        with futures.ThreadPoolExecutor(workers) as pool:
            for tx, err in pool.map(one, hashes):
                if err:
                    unread.append(err)
                else:
                    data['txs'].append(tx)
        if unread:
            problems.append('%d transactions could not be read (first: %s)' % (len(unread), unread[0][:200]))

    def identify():
        ids = sorted({lg['topics'][1] for tx in data['txs'] for lg in tx['logs']
                      if lg['address'] == net['pool_manager'] and lg['topics'] and lg['topics'][0] in (V4_SWAP, V4_LIQUIDITY)}
                     - set(data['pools']))
        progress('  %d v4 pools to identify' % len(ids))
        for pid in ids:
            try:
                raw = rpc('eth_call', [{'to': net['position_manager'], 'data': '0x86b6be7d' + pid[2:52] + '0' * 14}, 'latest'])
                words = [raw[2 + 64 * i:66 + 64 * i] for i in range(5)]
                if len(raw) >= 2 + 64 * 5 and int(words[1], 16) != 0:  # currency1 is zero only for an unknown pool
                    key = {'c0': '0x' + words[0][24:], 'c1': '0x' + words[1][24:], 'fee': int(words[2], 16),
                           'spacing': int(words[3], 16), 'hooks': '0x' + words[4][24:]}
                    if pool_id(key['c0'], key['c1'], key['fee'], key['spacing'], key['hooks']) == pid:
                        data['pools'][pid] = key
                        continue
                data['pools'][pid] = None
            except RpcError as e:
                data['pools'][pid] = None
                problems.append('a pool lookup failed: %s' % str(e)[:160])

    # every one of the leader's liquidity operations is read, whatever --max-txs cut: it alone decides a NO-GO
    ordered += sorted(set(ours) - set(ordered))
    progress('  %d transactions to read' % len(ordered))
    read(ordered)
    identify()
    # pools of a configured pair that are not at a usual tier (hooked, or an unusual fee), once seen, are searched too
    extra = {pid for pid, k in data['pools'].items() if k and is_configured_pair(k, bases, tokens)} - searched
    if extra:
        search(extra)
        more = sorted(set(ours) - {tx['hash'] for tx in data['txs']})
        read(more)
        identify()
    for tx in data['txs']:
        if tx['hash'] in ours:
            tx['leader_liquidity'] = sorted(ours[tx['hash']][1])
    if complete:
        data['liquidity_scan'] = sorted(searched)
    return data


# ------------------------------------------------------------------ analysis (pure: no network)
def _signed(word):
    v = int(word, 16)
    return v - (1 << 256) if v >> 255 else v


def _transfers(tx):
    out = []
    for lg in tx['logs']:
        t = lg['topics']
        if t and t[0] == TRANSFER and len(t) == 3 and len(lg['data']) == 66:
            out.append(('0x' + t[1][26:].lower(), '0x' + t[2][26:].lower(), lg['address'].lower(), int(lg['data'], 16)))
    return out


def _known_pools(data, bases, tokens):
    """The pools by id: those looked up, plus the hookless pools of the configured pairs at the usual tiers."""
    pools = dict(data.get('pools', {}))
    for pid, key in pair_pools(bases, tokens).items():
        if pools.get(pid) is None:
            pools[pid] = key
    return pools


def classify_tx(tx, leader, pm, bases, tokens, pools, position_manager=None):
    """What one transaction is to Mooch. `tokens` empty means a survey: every token is taken as followed."""
    survey = not tokens
    followed = None if survey else set(bases) | set(tokens)
    moved = _transfers(tx)
    out_all, in_all, net = {}, {}, {}
    legs_out, legs_in = [], []
    for frm, to, token, amount in moved:
        if amount == 0 or frm == to:
            continue
        if frm == leader:
            out_all[token] = out_all.get(token, 0) + amount
            net[token] = net.get(token, 0) - amount
            if to == pm and (followed is None or token in followed) and amount < 1 << 128:
                legs_out.append((token, amount))
        if to == leader:
            in_all[token] = in_all.get(token, 0) + amount
            net[token] = net.get(token, 0) + amount
            if frm == pm and (followed is None or token in followed) and amount < 1 << 128:
                legs_in.append((token, amount))
    swaps4, liquidity, venues = [], [], set()
    callers = {}  # pool id -> who called modifyLiquidity, per ModifyLiquidity log
    for lg in tx['logs']:
        t = lg['topics']
        if not t:
            continue
        if t[0] == V4_SWAP and lg['address'] == pm:
            venues.add('v4')
            words = [lg['data'][2 + 64 * i:66 + 64 * i] for i in range(6)]
            swaps4.append({'id': t[1], 'a0': _signed(words[0]), 'a1': _signed(words[1]), 'sqrt': int(words[2], 16),
                           'liquidity': int(words[3], 16)})
        elif t[0] == V4_LIQUIDITY and lg['address'] == pm:
            liquidity.append(t[1])
            callers.setdefault(t[1], set()).add('0x' + t[2][26:].lower() if len(t) > 2 else None)
        elif t[0] == V3_SWAP:
            venues.add('v3')
        elif t[0] == V2_SWAP:
            venues.add('v2')
    r = {'hash': tx['hash'], 'ts': tx['ts'], 'class': None, 'net': net, 'pair': None, 'buy': None, 'hooked': False,
         'size': None, 'liquidity': None, 'problem': None, 'looks_like_a_swap_to_the_watcher': False}
    if tx['status'] != 1:
        r['class'] = 'failed'
        return r
    sent_by_leader = tx['from'] == leader
    pm_touched = any((f == leader and t == pm) or (f == pm and t == leader) for f, t, _, a in moved if a)

    # what the watcher would do with the legs, whatever the transaction really is
    paired = len(legs_out) == 1 and len(legs_in) == 1 and legs_out[0][0] != legs_in[0][0]
    pair = None
    if paired:
        sold, bought = legs_out[0][0], legs_in[0][0]
        if (sold in bases) != (bought in bases):
            base, token = (sold, bought) if sold in bases else (bought, sold)
            if survey or token in tokens:
                pair = (base, token)

    # whose are the liquidity operations? All of them when the leader sent the transaction or paid or was paid by the
    # PoolManager in it; otherwise those the pool-side search attributed to the leader (`leader_liquidity`)
    attributed = tx.get('leader_liquidity') or []
    counted = liquidity if sent_by_leader or pm_touched else [pid for pid in liquidity if pid in attributed]
    if counted:
        kinds = set()
        for pid in counted:
            key = pools.get(pid)
            if key is None:
                if followed is None or any(t in followed for t in list(out_all) + list(in_all)):
                    kinds.add('unresolved')
                else:
                    kinds.add('other')
                continue
            both = {key['c0'].lower(), key['c1'].lower()}
            if not survey and is_configured_pair(key, bases, tokens):
                kinds.add('configured')
            elif survey and len(both & set(bases)) >= 1:
                kinds.add('with_a_base')
            else:
                kinds.add('other')
        r['class'] = 'liquidity'
        for k in ('configured', 'unresolved', 'with_a_base', 'other'):
            if k in kinds:
                r['liquidity'] = k
                break
        if 'unresolved' in kinds:
            r['problem'] = 'a liquidity operation in a pool that could not be identified (%s)' % tx['hash']
        r['looks_like_a_swap_to_the_watcher'] = pair is not None
        return r

    if liquidity and not survey and any(t in followed for t in list(out_all) + list(in_all)):
        for pid in liquidity:
            key = pools.get(pid)
            # a PositionManager position that the search did not attribute has an owner who is not the leader; any other
            # caller (a router, a contract) may be acting for the leader, which cannot be seen from here
            if key and is_configured_pair(key, bases, tokens) and callers.get(pid, set()) - {position_manager}:
                r['problem'] = ('liquidity in a configured pair changed in a transaction that moved the leader\'s tokens, and '
                                'it can neither be tied to the leader nor ruled out (%s)' % tx['hash'])

    both_directions = any(a != b for a in out_all for b in in_all)
    is_swap = bool(venues) and (bool(out_all) or sent_by_leader and (bool(in_all) or tx['value'] > 0)) or both_directions
    if pair is not None:
        r.update({'class': 'mirrorable', 'pair': pair, 'buy': legs_out[0][0] == pair[0]})
        used = [s for s in swaps4 if pools.get(s['id'])]
        r['hooked'] = any(pools[s['id']]['hooks'] != ZERO for s in used)
        if len(swaps4) == 1 and len(used) == 1:
            key = pools[used[0]['id']]
            if {key['c0'].lower(), key['c1'].lower()} == set(pair) and used[0]['sqrt'] and used[0]['liquidity']:
                base_is_0 = key['c0'].lower() == pair[0]
                reserve = (used[0]['liquidity'] << 96) // used[0]['sqrt'] if base_is_0 else used[0]['liquidity'] * used[0]['sqrt'] >> 96
                amount = abs(used[0]['a0'] if base_is_0 else used[0]['a1'])
                if reserve:
                    r['size'] = amount / reserve
        return r
    if not is_swap:
        r['class'] = 'not_a_swap'
        return r
    if paired:
        r['class'] = 'not_a_base_token_pair' if survey or (legs_out[0][0] in bases) == (legs_in[0][0] in bases) else 'token_not_followed'
    elif len(legs_out) > 1 or len(legs_in) > 1 or (len(legs_out) == 1 and len(legs_in) == 1):
        r['class'] = 'ambiguous_legs'
    elif not venues:
        r['class'] = 'unknown_venue'
    elif venues <= {'v2', 'v3'}:
        r['class'] = 'v2_or_v3_venue'
    elif venues != {'v4'}:
        r['class'] = 'mixed_venues'
    else:
        native = tx['value'] > 0 or any((pools.get(s['id']) or {}).get('c0') == ZERO for s in swaps4)
        direct_out = {t for f, to, t, a in moved if f == leader and to == pm and a}
        direct_in = {t for f, to, t, a in moved if f == pm and to == leader and a}
        if native and (not out_all or not in_all):
            r['class'] = 'native_eth_leg'
        elif set(out_all) - direct_out or set(in_all) - direct_in:
            r['class'] = 'router_or_custody'
        elif out_all and in_all and followed is not None and (set(out_all) | set(in_all)) - followed:
            r['class'] = 'token_not_followed'
        else:
            r['class'] = 'other_v4'
    return r


def analyze(data, bases, tokens):
    leader, pm = data['leader'].lower(), data['pool_manager'].lower()
    bases, tokens = [b.lower() for b in bases], [t.lower() for t in tokens]
    survey = not tokens
    pools = _known_pools(data, bases, tokens)
    posm = (data.get('position_manager') or '').lower() or None
    rows = [classify_tx(tx, leader, pm, set(bases), set(tokens), pools, posm)
            for tx in sorted(data['txs'], key=lambda t: (t['block'], t['hash']))]
    problems = list(data.get('problems', [])) + [r['problem'] for r in rows if r['problem']]
    if not survey:
        needed = set(pair_pools(bases, tokens)) | {
            pid for pid, k in data.get('pools', {}).items() if k and is_configured_pair(k, bases, tokens)}
        if needed - set(data.get('liquidity_scan', [])):
            problems.append('not every pool of the configured pairs was searched for the leader\'s liquidity operations')
    swaps = [r for r in rows if r['class'] not in ('failed', 'not_a_swap', 'liquidity')]
    mirrorable = [r for r in swaps if r['class'] == 'mirrorable']
    traded = set(tokens) if not survey else {r['pair'][1] for r in mirrorable}
    missed = [r for r in rows if r['class'] not in ('failed', 'mirrorable', 'liquidity')
              and any(r['net'].get(t, 0) < 0 for t in traded)]
    gaps = [b['ts'] - a['ts'] for a, b in zip(swaps, swaps[1:])]
    sizes = [r['size'] for r in mirrorable if r['size'] is not None]
    counts = {}
    for r in rows:
        name = r['class'] if r['class'] != 'liquidity' else 'liquidity_' + r['liquidity']
        counts[name] = counts.get(name, 0) + 1
    code = (data.get('code') or '0x').lower()
    account = 'plain account' if code == '0x' else 'EIP-7702 delegated account' if code.startswith('0xef0100') and len(code) == 48 else 'contract'
    traded_pairs = {r['pair'] for r in mirrorable}
    return {
        'leader': leader, 'account': account, 'survey': survey, 'bases': bases, 'tokens': tokens,
        'from_block': data['from_block'], 'to_block': data['to_block'], 'from_ts': data['from_ts'], 'to_ts': data['to_ts'],
        'days': (data['to_ts'] - data['from_ts']) / 86400, 'transactions': len(rows), 'swaps': len(swaps),
        'mirrorable': len(mirrorable), 'buys': sum(1 for r in mirrorable if r['buy']),
        'sells': sum(1 for r in mirrorable if not r['buy']),
        'share': len(mirrorable) / len(swaps) if swaps else None, 'counts': counts,
        'liquidity_in_configured_pairs': counts.get('liquidity_configured', 0),
        'liquidity_with_a_base': counts.get('liquidity_with_a_base', 0),
        'liquidity_read_as_swaps': sum(1 for r in rows if r['class'] == 'liquidity' and r['looks_like_a_swap_to_the_watcher']),
        'missed_exits': len(missed), 'missed_exit_examples': [r['hash'] for r in missed[:3]],
        'hooked': sum(1 for r in mirrorable if r['hooked']),
        'median_gap_s': statistics.median(gaps) if gaps else None,
        'median_trade_size': statistics.median(sizes) if sizes else None, 'max_trade_size': max(sizes) if sizes else None,
        'sized_trades': len(sizes),
        'pairs_never_traded': [] if survey else [(b, t) for b in bases for t in tokens if (b, t) not in traded_pairs],
        'problems': problems, 'rows': rows,
    }


def verdict(a):
    """(verdict, reasons). See the README's "The verdict". Pure."""
    hard = []
    if a['account'] == 'contract':
        hard.append('the wallet is a contract, not a plain or EIP-7702 account')
    if a['liquidity_in_configured_pairs']:
        hard.append('it added or removed liquidity in a configured pair (%d transactions)' % a['liquidity_in_configured_pairs'])
    short = a['days'] < MIN_WINDOW_DAYS - 0.001
    complete = not a['problems'] and not short
    bot = a['swaps'] >= BOT_MIN_SWAPS and a['median_gap_s'] is not None and a['median_gap_s'] < BOT_MEDIAN_GAP_SECONDS
    bot_text = 'bot-like cadence: %d swaps with a median gap of %.0f s (under %d)' % (a['swaps'], a['median_gap_s'] or 0, BOT_MEDIAN_GAP_SECONDS)
    if complete:
        per_week = a['mirrorable'] * 7 / a['days']
        if per_week < MIN_MIRRORABLE_PER_7_DAYS:
            hard.append('%.1f mirrorable swaps per 7 days (needs %d)' % (per_week, MIN_MIRRORABLE_PER_7_DAYS))
        if a['share'] is not None and a['share'] < NO_GO_SHARE:
            hard.append('%.0f%% of its swaps are mirrorable (under %.0f%%)' % (100 * a['share'], 100 * NO_GO_SHARE))
        if bot:
            hard.append(bot_text)
    if hard:
        return 'NO-GO', hard
    soft = []
    if a['problems']:
        soft.append('PARTIAL DATA: ' + '; '.join(a['problems'][:3]) + (' (and %d more)' % (len(a['problems']) - 3) if len(a['problems']) > 3 else ''))
    if short:
        soft.append('the window is %.2f days, short of %d: too little to say GO' % (a['days'], MIN_WINDOW_DAYS))
    if a['survey']:
        soft.append('no configured pairs were given: every token was assumed allowlisted')
    if a['swaps'] == 0:
        soft.append('no swap at all in the window')
    elif a['share'] < CAUTION_SHARE:
        soft.append('%.0f%% of its swaps are mirrorable (under %.0f%%)' % (100 * a['share'], 100 * CAUTION_SHARE))
    if a['missed_exits']:
        soft.append('%d missed exits: it sold or moved away a followed token by a route Mooch cannot see' % a['missed_exits'])
    if a['hooked']:
        soft.append('%d mirrorable swaps went through a hooked pool' % a['hooked'])
    if a['median_trade_size'] is not None and a['median_trade_size'] > CAUTION_TRADE_SIZE:
        soft.append('its median trade is %.1f%% of the origin pool\'s base side (over %.0f%%)' % (100 * a['median_trade_size'], 100 * CAUTION_TRADE_SIZE))
    if a['liquidity_with_a_base']:
        soft.append('it provides liquidity in pools with a base asset: none of them may be a pair you configure')
    if not complete:
        if a['mirrorable'] < MIN_MIRRORABLE_PER_7_DAYS:
            soft.append('only %d mirrorable swaps seen: %d in 7 days is not shown' % (a['mirrorable'], MIN_MIRRORABLE_PER_7_DAYS))
        if bot:
            soft.append(bot_text + ', in data too short or partial to decide it')
    if soft:
        return 'CAUTION', soft
    assert complete, 'never GO on partial data'
    return 'GO', ['the coverage rule is met in this window']


def _when(ts):
    return time.strftime('%Y-%m-%d %H:%M UTC', time.gmtime(ts))


def render(a, v, reasons):
    lines = ['Leader %s (%s)' % (a['leader'], a['account']),
             'Window: blocks %d to %d, %s to %s (%.2f days)' % (a['from_block'], a['to_block'], _when(a['from_ts']), _when(a['to_ts']), a['days']),
             'Pairs: ' + ('SURVEY, bases %s, any token' % ', '.join(a['bases']) if a['survey']
                          else 'bases %s; tokens %s' % (', '.join(a['bases']), ', '.join(a['tokens']))),
             'Transactions with a leader ERC20 transfer: %d. Swaps: %d. Mirrorable: %d (%d buys, %d sells)%s'
             % (a['transactions'], a['swaps'], a['mirrorable'], a['buys'], a['sells'],
                '' if a['share'] is None else ', %.1f%% of swaps' % (100 * a['share']))]
    for name, n in sorted(a['counts'].items(), key=lambda kv: (-kv[1], kv[0])):
        lines.append('  %-28s %d' % (name, n))
    if not a['survey']:
        lines.append('Liquidity operations by the leader in a configured pair: %d' % a['liquidity_in_configured_pairs'])
    lines.append('Missed exits: %d%s' % (a['missed_exits'], '' if not a['missed_exit_examples'] else ' (e.g. %s)' % a['missed_exit_examples'][0]))
    lines.append('Liquidity operations the watcher would read as swaps: %d' % a['liquidity_read_as_swaps'])
    lines.append('Mirrorable swaps through a hooked pool: %d' % a['hooked'])
    lines.append('Median gap between swaps: %s' % ('-' if a['median_gap_s'] is None else '%.0f s' % a['median_gap_s']))
    lines.append('Trade size against the origin pool\'s base side: %s'
                 % ('not measurable' if a['median_trade_size'] is None else 'median %.3f%%, max %.3f%% (%d single-pool swaps)'
                    % (100 * a['median_trade_size'], 100 * a['max_trade_size'], a['sized_trades'])))
    if a['pairs_never_traded']:
        lines.append('Configured pairs never traded: ' + '; '.join('%s/%s' % p for p in a['pairs_never_traded']))
    if a['problems']:
        lines.append('PARTIAL DATA: %d problem(s)' % len(a['problems']))
        lines += ['  - ' + p for p in a['problems'][:10]]
    lines.append('')
    lines.append('VERDICT: %s' % v)
    lines += ['  - ' + r for r in reasons]
    if not a['survey']:
        lines.append('A new token also needs tools/gas_probe.py before you allowlist it.')
    return '\n'.join(lines)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('--network', choices=sorted(NETWORKS), help='which chain the leader trades on')
    p.add_argument('--leader')
    p.add_argument('--rpc', help='default: the network\'s public RPC')
    p.add_argument('--base', action='append', default=[], help='a configured base (origin address); repeatable')
    p.add_argument('--token', action='append', default=[], help='an allowlisted token (origin address); repeatable')
    span = p.add_mutually_exclusive_group()
    span.add_argument('--hours', type=float)
    span.add_argument('--days', type=float)
    span.add_argument('--from-block', type=int)
    p.add_argument('--to-block', type=int, help='with --from-block (default: the head)')
    p.add_argument('--max-txs', type=int, default=2000)
    p.add_argument('--max-liquidity-events', type=int, default=5000, help='liquidity operations to attribute, at most')
    p.add_argument('--workers', type=int, default=4)
    p.add_argument('--save', help='also write the fetched data here')
    p.add_argument('--load', help='analyse a file written by --save instead of fetching')
    p.add_argument('--json', help='also write the result here')
    args = p.parse_args(argv)
    if args.load:
        with open(args.load) as f:
            data = json.load(f)
        bases = args.base or data.get('bases', [])
        tokens = args.token or data.get('tokens', [])
    else:
        if not (args.network and args.leader and (args.hours or args.days or args.from_block is not None)):
            p.error('give --network, --leader and one of --hours, --days or --from-block (or use --load)')
        net = NETWORKS[args.network]
        bases, tokens = args.base or net['default_bases'], args.token
        if not bases:
            p.error('this network has no default bases: give --base')
        rpc = Rpc(args.rpc or net['rpc'])
        head = int(rpc('eth_blockNumber', []), 16)
        if args.from_block is not None:
            first, last = args.from_block, args.to_block if args.to_block is not None else head - 5
        else:
            last = head - 5
            per_block = (block_time(rpc, last) - block_time(rpc, last - 1000)) / 1000
            seconds = args.hours * 3600 if args.hours else args.days * 86400
            first = last - int(seconds / per_block + 0.999)
        print('Reading blocks %d to %d ...' % (first, last), file=sys.stderr)
        data = fetch(rpc, net, args.leader, first, last, args.max_txs, args.workers, lambda m: print(m, file=sys.stderr),
                     bases, tokens, args.max_liquidity_events)
        data.update(bases=bases, tokens=tokens)
        if args.save:
            with open(args.save, 'w') as f:
                json.dump(data, f)
    result = analyze(data, bases, tokens)
    v, reasons = verdict(result)
    print(render(result, v, reasons))
    if args.json:
        with open(args.json, 'w') as f:
            json.dump(dict(result, verdict=v, reasons=reasons), f, indent=1)
    return {'GO': 0, 'CAUTION': 1, 'NO-GO': 2}[v]


if __name__ == '__main__':
    try:
        sys.exit(main())
    except RpcError as e:
        print('could not run: %s' % e, file=sys.stderr)
        sys.exit(3)
