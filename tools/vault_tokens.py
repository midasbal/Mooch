#!/usr/bin/env python3
"""Every token ever configured on a vault, from its TokenConfigured logs. Used by `check()` (over ffi) when
VAULT_FROM_BLOCK is set, so that it can examine pools of tokens that are neither watched nor declared.

  vault_tokens.py RPC_ENV_VARIABLE VAULT FROM_BLOCK

Prints the tokens' origin addresses, ABI-encoded as address[]. If ANY part of the range cannot be read it prints nothing
and exits 1: a partial list is never returned. The public Base Sepolia RPC allows 200 blocks per query, about 43 seconds
of chain time, so a scan from long ago takes thousands of queries.
"""
import concurrent.futures as futures
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from leader_coverage import Rpc, RpcError, topic  # noqa: E402

CHUNK = 200
TOKEN_CONFIGURED = topic('TokenConfigured(address,address,address,uint24,int24)')


def scan(rpc, vault, from_block, to_block, chunk=CHUNK, workers=4):
    """The remote token addresses, sorted. Raises RpcError if any chunk fails."""
    if from_block > to_block:
        raise RpcError('the start block is beyond the head')

    def one(start):
        return rpc('eth_getLogs', [{'address': vault, 'topics': [TOKEN_CONFIGURED], 'fromBlock': hex(start),
                                    'toBlock': hex(min(start + chunk - 1, to_block))}])

    found = set()
    with futures.ThreadPoolExecutor(workers) as pool:
        for logs in pool.map(one, range(from_block, to_block + 1, chunk)):
            found.update('0x' + lg['topics'][1][-40:].lower() for lg in logs)
    return sorted(found)


def encode(addresses):
    words = [32, len(addresses)] + [int(a, 16) for a in addresses]
    return '0x' + ''.join('%064x' % w for w in words)


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 1
    url = os.environ.get(argv[0])
    if not url:
        print('the environment variable %s is not set' % argv[0], file=sys.stderr)
        return 1
    rpc = Rpc(url)
    try:
        head = int(rpc('eth_blockNumber', []), 16)
        tokens = scan(rpc, argv[1], int(argv[2]), head)
    except (RpcError, ValueError) as e:
        print('the scan is incomplete: %s' % str(e).replace(url, '<rpc>'), file=sys.stderr)
        return 1
    print(encode(tokens))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
