# AGENTS.md

Operating notes for AI coding agents (Claude Code, Codex, Cursor, Copilot and others) working in this repository. Everything here is derived from the files actually in the tree, so trust it over guesses, and update it when the facts change.

## What this repository is

A Uniswap v4 hook (Solidity, Foundry) for pegged pairs that prices at parity plus a signed spread and pays arbitrageurs a rebate from a stability fund filled by its own imbalance surcharge. Unaudited.

- Homepage: https://reserve-stable.pages.dev
- Source: https://github.com/nirholas/reserve-stable
- Primary language: Solidity
- License: Apache License 2.0 (see the LICENSE file)

## Repository layout

- `src/hooks/ReserveStableHook.sol`: the hook. `src/base/ForgeCurveHook.sol`: custom-curve base (OpenZeppelin `BaseCustomCurve`, ERC-20 shares, metadata). `src/libraries/FeeMath.sol`: the saturating curve. `src/demo/`: `DemoRouter` and `DemoToken` for the site's demo.
- `test/`: `ReserveStableHook.t.sol` (24 tests), `DeployScript.t.sol` (2 tests), `utils/ForgeTest.sol`.
- `script/Deploy.s.sol`: mines the CREATE2 salt and deploys. It reads `PRIVATE_KEY` and nine pool terms from the environment (see `.env.example`). `script/DeployLocal.s.sol`: local demo deploy.
- `web/`: the site source. `node web/build.mjs` writes `web/dist`.
- `docs/`: deploying and integrating notes. `hook.json`: the manifest `specURI()` points at.
- `lib/`: git submodules. Clone with `--recurse-submodules`.

## Setup

```bash
git clone --recurse-submodules https://github.com/nirholas/reserve-stable
cd reserve-stable
```

No npm install is needed. Foundry is required for the contracts; Node is only used for `node web/build.mjs`.

## Commands

| Task | Command |
|---|---|
| build contracts | `forge build` |
| test (30 tests) | `forge test` |
| build the site | `node web/build.mjs` |

Run `forge test` before you consider a change finished. If a command fails on code you did not touch, say so in your report instead of skipping it.

## Hook rules

- The hook's callbacks are fixed by the low 14 bits of its address (mask `0x2a88`). Changing `getHookPermissions()` changes the salt that must be mined.
- All parameters are constructor arguments. The hook serves one pool.
- `stabilityFund` is a counter. The hook holds the reserves as ERC-6909 claims, so do not describe it as holding no funds.
- It is unaudited. Do not call it audited or production-ready.

## Conventions

- `.env` files are gitignored; never commit credentials, and read configuration from environment variables.
- Read the surrounding code before adding to it, and match its naming, file organisation and error-handling style.
- Keep `README.md` accurate: if a change alters behaviour, commands or configuration, update the docs in the same commit.
- Do not leave TODO comments, stub functions, placeholder data or commented-out code behind. Finish what you start or leave it out.
- Small, focused commits with a subject line that describes the change, not the act of committing.

## Where to raise things

- Bugs and feature requests: https://github.com/nirholas/reserve-stable/issues
- Questions and ideas: https://github.com/nirholas/reserve-stable/discussions
- Security issues: report privately at https://github.com/nirholas/reserve-stable/security/advisories/new, never in a public issue.
