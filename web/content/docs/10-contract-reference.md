---
title: Contract reference
summary: Every function, event and skip reason, copied out of the compiled ABI and the source by a script, so the page cannot be wrong in a way the compiler isn't.
group: dev
order: 10
mark: reference
github: src/MoochVault.sol
related: architecture,deploy-your-own,testing
---

This page is generated at build time from the compiled ABI of the deployed build and from the `SkipReason` enum in `src/MoochVault.sol`. If the contracts change, the page changes with them. The source is the authority: read the NatSpec there for what each function promises.

The vault emits `Mirrored` or `Skipped` for every callback it processes. A swap that never reaches the vault leaves no event there.

<!-- generated:contract-reference -->
