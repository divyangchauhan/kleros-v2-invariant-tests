# Kleros V2 Invariant Tests

[![Verification Smoke Tests](https://github.com/divyangchauhan/kleros-v2-invariant-tests/actions/workflows/tests.yml/badge.svg)](https://github.com/divyangchauhan/kleros-v2-invariant-tests/actions/workflows/tests.yml)

Foundry, Halmos, and Echidna test suites for the Kleros V2 arbitration contracts. The repository packages invariant fuzzing, symbolic/formal properties, differential models, and an Echidna stateful harness into a small, reproducible public project.

This is not an audit report and does not claim an audit scope. It is a focused verification test package: the upstream contracts are kept unmodified, and the local code is limited to tests, harnesses, fixtures, configuration, and documentation.

> Attribution: the contracts under test are part of [Kleros V2](https://github.com/kleros/kleros-v2), MIT licensed by Kleros. They are included as the pinned git submodule `lib/kleros-v2`. The tests, harnesses, fixture mock, docs, and configuration in this repository are MIT licensed by Divyang Chauhan.

## Highlights

- Foundry invariant suites covering staking, dispute lifecycle, and sortition tree behavior.
- Halmos-compatible symbolic tests for arithmetic, reward distribution, phase transitions, and delayed-stake queue logic.
- Differential, cross-contract, and economic fuzz models for reference checking and incentive reasoning.
- Echidna stateful harness that drives staking, unstaking, dispute creation, drawing, voting, execution, and delayed-stake processing.
- Findings documentation for 133 verified positive properties and 4 issues surfaced by the tests.

## Scope

| Area | Tooling | Files | Properties |
| --- | --- | --- | --- |
| Staking invariants | Foundry invariant fuzzing | `test/foundry/KlerosCore_StakingInvariant.t.sol` | PNK conservation, stake accounting, lock coverage, delayed-stake cursor bounds, court parent validity |
| Dispute lifecycle invariants | Foundry invariant fuzzing | `test/foundry/KlerosCore_DisputeLifecycleInvariant.t.sol` | draw/vote/execute lifecycle bounds, reward and fee caps, period validity, PNK-at-stake consistency |
| Sortition tree invariants | Foundry invariant fuzzing | `test/foundry/KlerosCore_SortitionTreeInvariant.t.sol` | parent/child tree consistency, court-list integrity, dispute-kit consistency |
| Arithmetic and state-machine properties | Halmos / Foundry-style symbolic tests | `test/halmos/*.t.sol` | penalty bounds, lock/unlock arithmetic, reward distribution, phase transitions, delayed-stake index integrity |
| Differential, cross-contract, and economic models | Foundry fuzz tests | `test/foundry/fuzz/*.t.sol` | reference-model agreement, cross-contract conservation, incentive and rounding properties |
| Stateful property harness | Echidna | `test/echidna/EchidnaStaking.sol` | long-running staking and sortition campaigns through public `echidna_` properties |

The Kleros V2 submodule is pinned at:

```text
595a219e50b38aa20fabcfeda31d4ac2c51a780e
```

## Findings

The most important issues encoded by the test suites are:

| Finding | Severity | Source |
| --- | --- | --- |
| Stale sortition tree values after multi-court penalties | Medium | `INV-10`, `INV-ST4`, `echidna_courtStakeSumConsistency` |
| Parent court tree value can become lower than child court tree value | Medium | `INV-ST1`, `echidna_parentGeChildTreeValue` |
| `lockedPnk` can exceed `stakedPnk` and the core PNK balance | Low | `INV-2`, `FV-LU8`, `echidna_coreCoversLocked` |
| Separate integer divisions can leave up to 1 wei locked | Info | `FV-LU11`, `DIFF-5` |

See [docs/findings.md](docs/findings.md) and [docs/invariants.md](docs/invariants.md) for the fuller property list and rationale.

## Quick Start

```bash
git clone --recurse-submodules https://github.com/divyangchauhan/kleros-v2-invariant-tests.git
cd kleros-v2-invariant-tests
npm install
forge build
npm test
```

If you cloned without submodules:

```bash
git submodule update --init --recursive
```

Install the verification tools:

```bash
curl -L https://foundry.paradigm.xyz | bash
foundryup
pip install halmos
```

For Echidna, either install the native binary or use Docker via `scripts/run-echidna.sh`.

## Commands

Run the passing Forge smoke suite:

```bash
npm test
```

Run the symbolic/formal suites with Halmos:

```bash
halmos --match-contract 'FV_.*' --function test
```

Halmos solving time depends on local solver and timeout settings. If a full run times out on arithmetic-heavy cases, run a single suite with `--match-contract FV_DelayedStakes` or increase the solver timeout.

Run the invariant suites to reproduce the documented findings:

```bash
forge test --match-path 'test/foundry/KlerosCore_*Invariant.t.sol' -vv
```

Some invariant suites intentionally encode known failing properties from the findings above, so the invariant command is expected to return failures until those upstream behaviors are changed.

Run the Echidna staking campaign:

```bash
./scripts/run-echidna.sh
```

For a fast Docker smoke run:

```bash
./scripts/run-echidna.sh --test-limit 1 --seq-len 1
```

## Layout

```text
.
|-- foundry.toml
|-- remappings.txt
|-- echidna.yaml
|-- lib/
|   `-- kleros-v2/          # upstream Kleros V2 submodule, unmodified
|-- test/
|   |-- echidna/            # Echidna harness and juror proxy
|   |-- fixtures/           # local test-only mock helpers
|   |-- foundry/            # invariant and fuzz tests
|   `-- halmos/             # symbolic/formal property tests
|-- docs/
|   |-- findings.md
|   `-- invariants.md
`-- scripts/
    `-- run-echidna.sh
```

## Relationship To Upstream

These suites target the pinned Kleros V2 commit shown above. The upstream contracts are not modified in this repository. The extra `test/fixtures/KlerosCoreMock.sol` file is a local test fixture that extends Kleros's mock with read-only helper functions needed by the invariants.

## License

Test suites, harnesses, fixture mock, docs, and configuration: MIT, copyright (c) 2026 Divyang Chauhan.

Contracts under `lib/kleros-v2`: MIT, copyright Kleros. See `lib/kleros-v2/LICENSE`.
