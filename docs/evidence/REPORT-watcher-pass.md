# Watcher pass

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** It describes the watcher as built on its date.

2026-11-30. `MoochVault.sol` is unchanged (byte-identical). No git, deploys or live transactions. **Not deployed.**

## Result

- **Full suite: 370 passed, 0 failed** (340 before; 28 new watcher tests, 2 new fork tests). Vault invariant campaign: 640 x 500, **320,000 calls, 0 reverts**, 384 s, `--fuzz-seed 1`.
- **Scoped mutation (ownership and reserve latch): 29 of 29 killed.**
- **`react()` worst case on the real system contract (Lasna fork), with a threshold crossing: 153,744 gas**, against a 900,000 cap.
- **Reserve reads of the system contract: left out. Fund the watcher by direct transfer.**
- Size: 7,184 to 8,315 bytes.
- No separate adversarial read of this diff yet (PLAN.md step 5).

## What changed

### 1. Two-step ownership

`OWNER` moved from immutable to storage. The `OWNER()` getter keeps its name. The constructor takes the owner as a **new last argument**; zero is rejected. `transferOwnership`, `cancelOwnershipTransfer`, `acceptOwnership`, `pendingOwner`, the events and `NotPendingOwner` mirror the vault. A pending owner has no powers; the current owner keeps all of them until acceptance. A retired watcher can still change hands and return its reserve.

- **The accepting account needs lREACT for gas on Lasna.** `acceptOwnership` is its own transaction. Fund that account before proposing.
- **Deploy with the deployer as owner.** `setVault` is owner-only, and the script's `check()` and vault step require `OWNER()` to be the deployer key. Hand over after the setup is finished.
- **Deploy script:** the minimum change so it compiles and behaves as before: an `owner` field in its watcher config, set to the deployer. Both `OWNER()` reads are untouched.

### 2. Reserve signal

- `setReserveThresholds(low, critical)`, wei, owner only. `critical <= low`. `low = 0` turns the signal off, which is **the default**. `critical = 0` leaves only the low tier; equal values leave only the critical one.
- The balance is read **first in `react()`**, so every billed reaction observes, including ones that return early. Also on `withdrawReserve` and `coverDebt` (before and after) and on a threshold change.
- `ReserveLow(level, balance, threshold)` fires once when the balance is first seen in a worse tier than the stored one. A better tier re-arms silently. Falling through both tiers at once gives **one** Critical event. A partial top-up from Critical to Low re-arms only Critical. A balance equal to a threshold is not below it.
- The three fields share one new storage slot. The slot `react()` already reads is unchanged.
- `receive` is not overridden, so 2,300-gas transfers still fund the watcher. A top-up is seen at the next observation.

**Limits.**
- A charge is taken after `react()` returns, so a crossing shows at the **next** reaction.
- **Once the watcher is in debt it gets no reactions, so no further event can fire.** Set both thresholds at many reactions' worth.
- The deploy script does not call the setter yet, so **a redeploy today would ship with the signal off**.
- The threshold numbers are open. The legs-only cost per swap has not been measured; the short soak provides it. Do not reuse the old soak figure, which was for the three-reaction design.

### 3. `coverDebt()`

Permissionless and payable, so one call can fund and clear. It pays exactly the debt, reverts if the balance is short, and leaves any excess for the owner. It works while paused or retired.

**Is it the correct route? Yes, per the library.**
- `AbstractReactive` sets the service provider to the system contract (`0x8888...8888`).
- `AbstractPayer._coverDebt()` reads `debt(address(this))` and sends exactly that amount to it, as a plain value transfer from the debtor.
- `IPayable`, which the system interface extends, describes that `receive` as: "Allows contracts to pay their debts and resume subscriptions."

**On the real system contract** (`test_F5_coverDebtSettlesADebtOnTheRealSystemContract`): a zero-debt call moves nothing. I then planted a 0.01 debt by writing the storage slot that `debt()` reads (found by probing). `coverDebt()` from a stranger brought the real contract's `debt` to zero, and exactly 0.01 left the watcher.

**Not shown:** how the network creates a debt, whether deliveries resume afterwards (the docs say they do), and whether events missed while in debt are replayed (the docs do not say; assume lost). Nothing was rehearsed live. `coverDebt` needs the whole debt available; the documented alternative is the system's `depositTo(watcher)`.

The vault's `coverDebt` is still tested with a real debt against a mock only. The same planting technique could be tried on the Base Sepolia proxy with a test-only change; I did not do it.

### 4. `VERSION` = 2

## Reserve-read decision

**Not needed, so not included.** I ran no fork check of those two reads inside `react()`: it was the condition for including them, and neither earns its place.

| Read | Why it adds nothing |
|---|---|
| `debt(watcher)` | Reactive documents that execution stops while debt is above zero, and that the check comes before `react()` is called. Read inside `react()`, it could only be zero |
| `reserves(watcher)` | Direct funding creates none (read on Lasna on 2026-11-20: balance 4.5596, reserves 0, debt 0). They exist only after `depositTo` |

Both rest on **Reactive's documentation** (quoted in RESEARCH-reactive-guarantees.md), not on a live outage test.

**Consequence: fund by direct transfer** (the constructor value or a plain send).
- **Funded only through `depositTo`:** the balance sits below the thresholds. The signal fires once and cannot warn again as the credit runs out. It is useless in that setup.
- **Both kinds of funds:** the docs say charges use reserves first, and the balance is collected only when reserves are empty. The balance alone then **understates** the runway, so the warning is not late.
- **`depositTo` used to revive a stalled watcher:** anything above the debt becomes reserves, which is the mixed case above.
- **One blind spot:** the docs also describe a failed collection (`pay()` exceeding the system's payment budget) leaving debt behind. That would stall the watcher whatever its balance. Our `pay()` is the library's, and it collected normally through the earlier soak.

## Gas

**Real system contract, Lasna fork, cold storage, same harness on the old and new source:**

| Leg | Before | Signal off | On, no crossing | **Crossing** |
|---|---|---|---|---|
| First (worst on Lasna) | 146,567 | 148,784 | 148,992 | **153,744** |
| Completing, with the callback request | 80,080 | 82,307 | 82,515 | 87,258 |

- Cost on every reaction: about **2,200 gas**, even with the signal off (one storage read); about 200 more when on. A crossing adds about 4,800 on top of that, **7,177 over the old code** in total. Crossings are rare.
- **The earlier "current figure"** (`test_F2`'s own method): 148,682 before, 150,899 after (+2,217, signal off). Its method differs from the table's, so compare 153,744 with 146,567.
- With the 100,000 surcharge, 2,200 gas is about **1 percent more per reaction** in fees.

**Mock system contract** (it stores each callback request, so the completing leg looks far costlier than on Lasna):

| Case | Before | After |
|---|---|---|
| Integration, first / completing leg, signal off | 149,357 / 355,288 | 151,574 / 357,537 |
| Unit, cold, crossing: first / completing leg | not applicable | 153,552 / 359,505 |

## Tests

- **28 new watcher tests:** the explicit owner and kept getter; propose, accept, cancel and replace; every owner-only call refused to a non-owner; handover while retired and while detecting; both tiers, boundaries, one event per crossing and re-arming; each observation point; detection unaffected when a crossing hits the confirming leg; the 2,300-gas transfer; `coverDebt`; gas.
- **Fork:** `test_F5` (above) and `test_F6` (the gas table). They are two tests added to the existing fork file.
- **Support changes:** the new constructor argument in three test files and the fork config. `MockSystem` can now hold a debt that payments reduce; it was fixed at zero.

## Mutation

Script: `script/mutate_watcher_pass.py`; results: `mutation-watcher-pass.jsonl`. Scratch copies only. The unmodified copy is required to pass first. The copies leave out the vault, fork and invariant tests, which do not exercise these paths.

| Group | Killed |
|---|---|
| Ownership (O01 to O13): constructor, propose, accept, cancel, access, event | 13 of 13 |
| Reserve latch (R01 to R16): storing and re-arming, boundaries, threshold rules, every observation point | 16 of 16 |

`coverDebt`'s own payment logic is the library's and was not mutated.

## Follow-ups for step 5 (in PLAN.md)

- Call `setReserveThresholds` from the deploy script, and have `check()` verify the thresholds, both `VERSION` values and that no owner is pending.
- Teach the soak driver `ReserveLow`.
- Fund by direct transfer only, and say so in the README checklist.
- One adversarial read of the vault and watcher diffs together.
