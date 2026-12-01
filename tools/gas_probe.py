#!/usr/bin/env python3
"""Gas probe: does every mirrored trade fit the gas the vault actually receives?

Runs test/probe/MoochGasProbe.t.sol on a PINNED Base Sepolia fork. Each case is delivered through the REAL callback proxy
with a transaction gas limit equal to the watcher's request, so what reaches the vault is what would reach it live. The
proxy's reserve is read from the live chain first. Nothing is sent; no key is used. (Forge itself loads a .env that lies
in the project folder.)

  gas_probe.py                                  the deployed test tokens
  gas_probe.py --candidate 0x..                 also a new token, with a tiny third-party position on its exit's path

Exit code: 0 every case fits; 1 a case does not fit; 2 the probe could not complete (never read that as a pass).
"""
import argparse
import json
import os
import re
import subprocess
import sys
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROXY = '0x476F44b11F5C942c58f4c8E3d0300E5710743585'
GETTERS = {'_extraGas': '0xe5563728', '_maxChargeGas': '0xe166e4f6'}  # checked against the signatures by the tests
DEFAULT_REQUEST = 800_000
CASES = ['first_buy', 'steady_buy', 'proportional_exit_25pct', 'full_exit_no_boundary', 'full_exit_third_party_on_path',
         'full_exit_third_party_4_bases_all_features']


SKIP_REASONS = ['Duplicate', 'Disabled', 'WrongLeader', 'InvalidPayload', 'NotBasePair', 'UnsupportedToken', 'InsufficientFunds',
                'InsufficientInventory', 'ZeroSize', 'GuardTripped', 'SwapFailed', 'ExposureExceeded', 'TokenCapExceeded',
                'WindowCapExceeded', 'BreakerTripped', 'BelowMinBuy', 'DrawdownTripped', 'CapacityExceeded', 'MarketUnfillable',
                'RatioOutOfBand', 'ExitOnly']  # MoochVault.SkipReason, in order (the tests compare it with the source)


def named(result):
    """'skipped, reason 17' with the vault's name for it."""
    m = re.fullmatch(r'skipped, reason (\d+)', result)
    return 'skipped: %s' % SKIP_REASONS[int(m.group(1))] if m and int(m.group(1)) < len(SKIP_REASONS) else result


def rpc(url, method, params):
    req = urllib.request.Request(url, data=json.dumps({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}).encode(),
                                 headers={'content-type': 'application/json', 'user-agent': 'mooch-tools'})
    with urllib.request.urlopen(req, timeout=60) as resp:
        answer = json.load(resp)
    if 'error' in answer:
        raise RuntimeError('%s: %s' % (method, str(answer['error'])[:160]))
    return answer['result']


def proxy_reserve(url, block):
    """{'_extraGas': n, '_maxChargeGas': n} at `block` ('latest' or a number)."""
    tag = block if isinstance(block, str) else hex(block)
    return {name: int(rpc(url, 'eth_call', [{'to': PROXY, 'data': sel}, tag]), 16) for name, sel in GETTERS.items()}


def parse(output):
    """The probe's report lines: (cases, pools, finished groups)."""
    cases, pools, done = [], {}, {}
    for raw in output.splitlines():
        line = raw.strip()
        f = line.split('|')
        if line.startswith('PROBE|') and len(f) == 9:
            cases.append({'group': f[1], 'case': f[2], 'fits': f[3] == '1', 'given': int(f[4]), 'needed': int(f[5]),
                          'used': int(f[6]), 'crossed': f[7] == '1', 'result': named(f[8])})
        elif line.startswith('PROBEPOOL|') and len(f) == 5:
            pools[f[1]] = {'token': f[2], 'pool': f[3], 'liquidity': f[4]}
        elif line.startswith('PROBEDONE|') and len(f) == 3:
            done[f[1]] = int(f[2])
    return cases, pools, done


def evaluate(cases, done, want_candidate, forge_rc):
    """(exit code, reasons). A case over budget is 1; anything missing or unexplained is 2; only a complete pass is 0."""
    groups = ['deployed'] + (['candidate'] if want_candidate else [])
    over = ['%s/%s: the vault receives %d, it needs %s (%s)'
            % (c['group'], c['case'], c['given'], c['needed'] or 'more than 3,000,000', c['result'])
            for c in cases if not c['fits'] or c['needed'] == 0 or c['needed'] > c['given']]
    missing = []
    for g in groups:
        got = [c['case'] for c in cases if c['group'] == g]
        if done.get(g) != len(CASES) or sorted(got) != sorted(CASES):
            missing.append('the %s group did not complete: %d of %d cases reported' % (g, len(got), len(CASES)))
    if over:
        return 1, over + missing
    if missing:
        return 2, missing
    if forge_rc != 0:
        return 2, ['forge failed although every reported case fits']
    return 0, []


def table(cases):
    rows = ['%-10s %-44s %10s %9s %9s %9s  %s' % ('group', 'case', 'vault gets', 'needs', 'headroom', 'uses', 'result')]
    for c in cases:
        head = c['given'] - c['needed'] if c['needed'] else None
        rows.append('%-10s %-44s %10d %9s %9s %9d  %s%s' % (
            c['group'], c['case'], c['given'], c['needed'] or '-', '-' if head is None else head, c['used'],
            'FITS' if c['fits'] else 'DOES NOT FIT: ' + c['result'], ' (crossed a boundary)' if c['crossed'] else ''))
    return '\n'.join(rows)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('--rpc', default=os.environ.get('BASE_SEPOLIA_RPC') or 'https://sepolia.base.org')
    p.add_argument('--block', type=int, help='the pinned block (default: 20 behind the head)')
    p.add_argument('--request', type=int, default=DEFAULT_REQUEST, help='the callback gas the watcher requests')
    p.add_argument('--candidate', help='a Base Sepolia token to probe as well')
    p.add_argument('--candidate-fee', type=int, default=3000)
    p.add_argument('--candidate-spacing', type=int, default=1000)
    p.add_argument('--json', help='write the result here')
    args = p.parse_args(argv)
    if args.candidate and not re.fullmatch(r'0x[0-9a-fA-F]{40}', args.candidate):
        p.error('--candidate is not an address')

    def hide(text):
        return text.replace(args.rpc, '<rpc>')

    try:
        if int(rpc(args.rpc, 'eth_chainId', []), 16) != 84532:
            raise RuntimeError('the RPC is not Base Sepolia')
        block = args.block or int(rpc(args.rpc, 'eth_blockNumber', []), 16) - 20
        live = proxy_reserve(args.rpc, 'latest')
        pinned = proxy_reserve(args.rpc, block)
    except Exception as e:  # every failure here is "could not complete"
        print('could not read the chain: %s' % hide(str(e)), file=sys.stderr)
        return 2
    keeps = sum(live.values())
    print('Callback proxy, read live: _extraGas %d + _maxChargeGas %d = %d kept back' % (live['_extraGas'], live['_maxChargeGas'], keeps))
    if pinned != live:
        print('The reserve changed since block %d (then %s): pin a newer block.' % (block, pinned), file=sys.stderr)
        return 2
    print('Fork pinned at Base Sepolia block %d; watcher request %d' % (block, args.request))

    env = dict(os.environ, GAS_PROBE_RPC=args.rpc, GAS_PROBE_BLOCK=str(block), GAS_PROBE_REQUEST=str(args.request),
               GAS_PROBE_CANDIDATE_FEE=str(args.candidate_fee), GAS_PROBE_CANDIDATE_SPACING=str(args.candidate_spacing),
               GAS_PROBE_CANDIDATE=args.candidate or '0x0000000000000000000000000000000000000000',
               GAS_PROBE_CALIBRATE_GIVEN='0')
    r = subprocess.run(['forge', 'test', '--match-contract', '^MoochGasProbe$', '--match-test', '^test_probe_(deployedPair|candidate)', '-vv'],
                       cwd=ROOT, env=env, capture_output=True, text=True)
    output = r.stdout + r.stderr
    cases, pools, done = parse(output)
    for group, info in pools.items():
        print('%s token %s: pool %s; %s' % (group, info['token'], info['pool'], info['liquidity']))
    if cases:
        print(table(cases))
        given = sorted({c['given'] for c in cases})
        print('Of the %d requested, the vault receives %d to %d. The proxy keeps %d; the other %d to %d is the delivery '
              'transaction\'s base cost and the proxy\'s own work before the call.'
              % (args.request, given[0], given[-1], keeps, args.request - keeps - given[-1], args.request - keeps - given[0]))
    code, reasons = evaluate(cases, done, bool(args.candidate), r.returncode)
    if code == 0:
        print('PASS: every case fits.')
    else:
        print('FAIL (a case does not fit):' if code == 1 else 'COULD NOT COMPLETE (not a pass):')
        for reason in reasons:
            print('  - ' + reason)
        if code == 2 or not cases:
            print(hide(output[-3000:]))
    if args.json:
        with open(args.json, 'w') as f:
            json.dump({'block': block, 'request': args.request, 'reserve': live, 'pools': pools, 'cases': cases, 'exit': code}, f, indent=1)
    return code


if __name__ == '__main__':
    sys.exit(main())
