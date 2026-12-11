# ReserveStable

ReserveStable is a Uniswap v4 hook (Solidity, Foundry) for pegged pairs such as two stablecoins. It replaces the swap curve with parity plus a signed spread: a trade that takes from the scarce side pays a surcharge, and a trade that takes from the abundant side earns a rebate, capped by a stability fund that only the surcharge fills. **Unaudited.**

- **Site:** https://reserve-stable.pages.dev
- **Catalogue:** https://hookforge.pages.dev
- **Contract:** [`src/hooks/ReserveStableHook.sol`](src/hooks/ReserveStableHook.sol)
- **Licence:** Apache-2.0

## What it does

| | |
|---|---|
| Callbacks | `beforeInitialize`, `beforeAddLiquidity`, `beforeRemoveLiquidity`, `beforeSwap`, `beforeSwapReturnsDelta` (address mask `0x2a88`) |
| Swap pricing | Replaces the v4 curve (it is a custom-curve hook on OpenZeppelin's `BaseCustomCurve`). Constant sum at parity, plus a signed spread in basis points. |
| Scarce side | Taking the side that is below half the pool pays `baseSpreadBps` up to `maxSpreadBps`. The part above the base is added to `stabilityFund`. |
| Abundant side | Taking the side that is above half the pool pays `baseSpreadBps` minus a rebate of up to `maxRebateBps`, and the rebate is capped by `stabilityFund`. |
| Floor | A swap that would leave either side below `minSideBps` of the pool reverts `BreaksFloor`. |
| Liquidity | No ticks. Providers use the hook's own `addLiquidity` and `removeLiquidity` and hold fungible ERC-20 shares. Liquidity added through the `PoolManager` reverts `LiquidityOnlyViaHook`. |
| Where the funds sit | The hook holds both reserves as ERC-6909 claims on the `PoolManager`. `stabilityFund` is a counter in normalized units, not a separate escrow. |
| Pools served | One. The first pool initialized with the hook is bound. |
| Admin | No owner, no pause switch, no upgrade path. All parameters are constructor arguments. |

## How it works

Stable pools of the Curve StableSwap kind price with a curve that is flat near parity and steep away from it, and they share a limitation: the only force restoring balance is the price the curve happens to quote. When one side runs low, the pool makes it expensive to take more, and then it waits. Nothing pays anybody to bring the missing side back.

Arbitrage does it eventually, if an external venue happens to make it worth doing, and if it does not, the pool sits lopsided with its deep side useless and its shallow side unusable. This pool prices at parity and adjusts with a signed spread rather than a curve. A trade that takes from the scarce side pays a spread that grows as that side gets scarcer, from `baseSpreadBps` up to `maxSpreadBps`.

That much is ordinary. The part that is not: the surcharge above the base rate is tracked in an explicit stability fund, and a trade that takes from the *abundant* side is paid a rebate, never more than that fund holds. Restoring the balance is not merely cheaper than breaking it, it can be profitable, and the reward grows with how badly the pool needs it.

The fund is what stops this being a subsidy with no source. It only ever grows from spread charged above the base rate, and no rebate can exceed it, so the pool never pays out more in rebates than it collected in surcharge. The fund is a counter, not a separate pot of tokens: all the tokens sit in the hook's reserves and LP shares redeem pro rata against them. Because the cap is on the counter, a rebate is paid out of what the surcharge already added to the reserves.

The round trip does not pay either. `maxRebateBps` is capped at `maxSpreadBps - baseSpreadBps` at construction, so a rebalancing trade can recover at most the surcharge that built up the fund, and the fund is empty while the pool is balanced. `test_aRoundTripLosesMoney` checks that breaking the balance and then selling back exactly what was received ends with less than it started.

Underneath both of those sits a floor: no swap may leave either side holding less than `minSideBps` of the pool. That is the band. A pegged pool that will sell the last unit of one side at any price is a pool that can be emptied, and no spread schedule fixes that, because the last unit is worth more than any finite fee.

Reserves are normalized to eighteen decimals from the units given at construction, so a six-decimal stablecoin and an eighteen-decimal one are compared correctly rather than off by a factor of a trillion.

## Prior art

Curve's StableSwap and the v4 hooks that reimplement it quote a flat-then-steep curve. Frax's AMOs, Angle's transmuter and Reflexer's redemption rate move a peg by minting or by changing a target, all with a governed controller. Dynamic-fee hooks price imbalance in one direction only, because a fee cannot be negative. A v4 pool that pays a bounded negative spread to whoever restores its balance, funded solely by the surcharge it collected while losing that balance, and provably unable to pay out more than it took in, is the contribution here.

## Where it does not help

Only sound for a genuinely pegged pair. The fund is denominated in normalized units and treats one side as interchangeable with the other, which is true while the peg holds and false the moment it does not: against an asset that has actually broken, this pool will pay a rebate for taking the good side and call it rebalancing. Pair it with a depeg guard rather than trusting it alone. The pricing is also constant-sum, so it never quotes anything but parity plus a spread, and it does not move the v4 pool price at all, which means it publishes no oracle a downstream contract can read.

## Using it

Every parameter is a constructor argument, fixed for the life of the deployment.

```solidity
// Deployed at a CREATE2 address whose low bits are 0x2a88 (script/Deploy.s.sol mines the salt).
// Example: currency0 has 6 decimals, currency1 has 18.
ReserveStableHook hook = new ReserveStableHook{salt: salt}(
    poolManager,
    1e6,      // unit0: one whole currency0
    1e18,     // unit1: one whole currency1
    4,        // baseSpreadBps: 0.04% at parity
    200,      // maxSpreadBps: 2.00% as a side runs out
    196,      // maxRebateBps: at most maxSpreadBps - baseSpreadBps
    0.25e18,  // halfPointWad
    500,      // minSideBps: neither side below 5% of the pool
    "Reserve Stable LP",
    "RSTBL-LP"
);

PoolKey memory key = PoolKey(currency0, currency1, 0, 60, IHooks(address(hook)));
poolManager.initialize(key, startingSqrtPriceX96);   // binds this pool to the hook
```

The test suite uses fee `0` and tick spacing `60` for the pool key. Liquidity goes through the hook, after approving both tokens to the hook:

```solidity
IERC20(token0).approve(address(hook), type(uint256).max);
IERC20(token1).approve(address(hook), type(uint256).max);

hook.addLiquidity(BaseCustomAccounting.AddLiquidityParams({
    amount0Desired: 100e6, amount1Desired: 100e18,
    amount0Min: 0, amount1Min: 0,
    deadline: block.timestamp + 1,
    tickLower: 0, tickUpper: 0,          // unused, no ticks
    userInputSalt: bytes32(0)
}));

hook.removeLiquidity(BaseCustomAccounting.RemoveLiquidityParams({
    liquidity: shares, amount0Min: 0, amount1Min: 0,
    deadline: block.timestamp + 1,
    tickLower: 0, tickUpper: 0, userInputSalt: bytes32(0)
}));
```

Swaps go through any v4 router. To read the price first, call `hook.quote(zeroForOne, exactInput, amount)`, `hook.adjustmentBps(zeroForOne)` (the marginal spread, negative when it is a rebate), `hook.stabilityFund()` and `hook.normalizedReserves()`.

### Parameters

| Constructor argument | Meaning | Limits |
|---|---|---|
| `unit0`, `unit1` | One whole unit of each currency (`10 ** decimals`), used to normalize reserves to 18 decimals | A power of ten up to `1e18`, else `InvalidUnit` |
| `baseSpreadBps` | Spread at parity, in basis points | Below `maxSpreadBps`, else `InvalidSpread` |
| `maxSpreadBps` | Spread as the outgoing side approaches empty | At most `1000` (10%), else `InvalidSpread` |
| `maxRebateBps` | Largest rebate a rebalancing trade can earn | At most `maxSpreadBps - baseSpreadBps`, else `RebateTooLarge` |
| `halfPointWad` | Imbalance (as a fraction of half the pool, 1e18 = 100%) at which the spread or rebate is halfway to its cap | Not zero, else `InvalidHalfPoint` |
| `minSideBps` | Smallest share of the pool either side may be left with | Above 0 and below 5000, else `InvalidFloor` |
| `shareName`, `shareSymbol` | Name and symbol of the LP share token | None |

## What it reverts with

| Error | Meaning |
| --- | --- |
| `AlreadyInitialized()` | Hook was already initialized. |
| `AmountTooSmall()` | A deposit was too small to mint any shares, or a withdrawal too small to return anything. |
| `BreaksFloor(uint256,uint256)` | The swap would push a side below the floor, which is the one thing this pool will not do. |
| `ERC20InsufficientAllowance(address,uint256,uint256)` | Indicates a failure with the `spender`’s `allowance`. Used in transfers. |
| `ERC20InsufficientBalance(address,uint256,uint256)` | Indicates an error related to the current `balance` of a `sender`. Used in transfers. |
| `ERC20InvalidApprover(address)` | Indicates a failure with the `approver` of a token to be approved. Used in approvals. |
| `ERC20InvalidReceiver(address)` | Indicates a failure with the token `receiver`. Used in transfers. |
| `ERC20InvalidSender(address)` | Indicates a failure with the token `sender`. Used in transfers. |
| `ERC20InvalidSpender(address)` | Indicates a failure with the `spender` to be approved. Used in approvals. |
| `ExpiredPastDeadline()` | A liquidity modification order was attempted to be executed after the deadline. |
| `FundInsolvent(uint256,uint256)` | A rebate came out larger than the fund backing it, which the quote is supposed to make impossible. |
| `InsufficientInitialLiquidity()` | The first deposit must exceed the permanently locked minimum. |
| `InvalidFloor()` | The floor must leave room to trade, so it has to be below half the pool. |
| `InvalidHalfPoint()` | The half point of the spread curve cannot be zero, or the spread jumps to its cap immediately. |
| `InvalidNativePayer(address)` | The native currency was settled on behalf of a `payer` other than the contract paying it. |
| `InvalidNativeValue()` | Native currency was not sent with the correct amount. |
| `InvalidSpread()` | The base spread must sit below the cap, and the cap below a tenth. |
| `InvalidUnit()` | A unit must be a power of ten no larger than 1e18, because that is what a token's decimals can produce. |
| `LiquidityOnlyViaHook()` | Liquidity was attempted to be added or removed via the `PoolManager` instead of the hook. |
| `NoReserves()` | The pool holds nothing yet, so there is no balance to price against. |
| `PoolNotInitialized()` | Pool was not initialized. |
| `RebateTooLarge()` | A rebate larger than the surcharge that funds it would make the round trip profitable. |
| `SafeERC20FailedOperation(address)` | An operation with an ERC-20 token failed. |
| `TooMuchSlippage()` | Principal delta of liquidity modification resulted in too much slippage. |
| `ValueTooLarge()` | A quantity too large to be represented as a signed integer, which no real reserve reaches. |

## The callbacks it claims

Uniswap v4 reads a hook's permissions from the low fourteen bits of its own address, which is why deploying one means mining a CREATE2 salt. This hook claims 5 of the fourteen:

- `beforeInitialize`
- `beforeAddLiquidity`
- `beforeRemoveLiquidity`
- `beforeSwap`
- `beforeSwapReturnsDelta`

Mask: `0x2a88`, so every deployment of this hook has an address ending in those bits.

## It says what it is, on-chain

Every hook in this family implements `IHookMetadata`: four view functions that let an indexer, a wallet, a router or an agent identify a hook from its address alone, with no registry in the loop.

```bash
cast call $HOOK "hookName()(string)"    # ReserveStable
cast call $HOOK "hookVersion()(string)" # 1.0.0
cast call $HOOK "specURI()(string)"     # the machine-readable manifest
cast call $HOOK "hookTags()(string[])"  # curve, stablecoin, custom-curve, rebalancing, no-admin
```

The manifest this repository ships as [`hook.json`](hook.json) is what `specURI()` points at.

## Build and test

```bash
git clone --recurse-submodules https://github.com/nirholas/reserve-stable
cd reserve-stable
forge build
forge test
```

Solidity 0.8.26, EVM version `cancun` (Uniswap v4 requires transient storage). Tested with Foundry 1.10.1.

## Deploy

```bash
# Dry run: mines the salt and prints the address without sending anything.
forge script script/Deploy.s.sol --rpc-url $RPC_URL

# For real.
forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast --verify
```

Needs `PRIVATE_KEY` and the pool terms in the environment (`UNIT0`, `UNIT1`, `BASE_SPREAD_BPS`, `MAX_SPREAD_BPS`, `MAX_REBATE_BPS`, `HALF_POINT_WAD`, `MIN_SIDE_BPS`, `SHARE_NAME`, `SHARE_SYMBOL`; see `.env.example`, and a missing one stops the script) and a funded deployer on the target chain. See [`docs/deploying.md`](docs/deploying.md).

## Status

**Unaudited.** Built on OpenZeppelin's `uniswap-hooks` base contracts and tested against a real `PoolManager` with 26 hook tests, 3 deploy-script tests and a stateful invariant suite. No third party has reviewed it. Read "where it does not help" above before putting money behind it.

Not affiliated with Uniswap Labs.

## FAQ

### What does ReserveStable do?

It prices swaps on a pegged pair at parity plus a signed spread instead of a curve. Taking the scarce side costs more (up to `maxSpreadBps`), and taking the abundant side is paid a rebate (up to `maxRebateBps`) out of a stability fund, so restoring balance is cheaper than breaking it.

### How is the spread computed?

From how far the outgoing side sits below or above half the pool, measured at the midpoint of the trade so a single large trade pays for how far it moves the pool. The surcharge rises from `baseSpreadBps` toward `maxSpreadBps`, and the rebate toward `maxRebateBps`, along a saturating curve whose halfway point is `halfPointWad`.

### Where does the stability fund live?

`stabilityFund` is a counter, in normalized 18-decimal units. It rises by the surcharge a trade paid above the base spread and falls by the rebate a trade received. The tokens themselves stay in the hook's reserves, and LP shares redeem pro rata against all of the reserves. The counter only limits how much rebate the pool will ever pay: a rebate larger than the fund is cut down to it, and `FundInsolvent` is the revert if the bookkeeping ever disagreed.

### Can a round trip make money?

The tests say no: `test_aRoundTripLosesMoney` pushes the pool out of balance and sells back exactly what it received, and the trader ends up with less. `maxRebateBps` cannot exceed `maxSpreadBps - baseSpreadBps`, so a rebalancing trade recovers at most what the surcharge took.

### How do I add and remove liquidity?

Call the hook's `addLiquidity` and `removeLiquidity` (after approving both tokens to the hook). Deposits come in at the pool's current ratio and mint ERC-20 shares. The first deposit mints `sqrt(amount0 * amount1)` shares minus 1000 that stay locked in the hook. Later deposits are trimmed to the reserve ratio, with the amounts taken rounded up so rounding never moves value from the providers already in to the one joining. Adding or removing liquidity through the `PoolManager` reverts `LiquidityOnlyViaHook`.

### Can one deployment serve several pools?

No. The first pool initialized with the hook is bound, and a second initialization reverts `AlreadyInitialized`.

### What stops one side being drained?

The floor. A swap that would leave either side below `minSideBps` of the pool reverts `BreaksFloor`. It must be below 50% (`InvalidFloor`).

### Is it safe for any token pair?

No. It treats the two assets as interchangeable, which is only true while the peg holds. If one asset depegs, the pool still pays a rebate for taking the good side. Pair it with a depeg guard. It also never moves the v4 pool price, so it publishes no oracle.

### Is it audited?

No. Nobody outside this repository has reviewed it. Read the contract, "Where it does not help" above and `test/ReserveStableHook.t.sol` first.

### How do I deploy it and run the tests?

`forge test` runs the suite (30 tests passed with Foundry 1.10.1 on 2026-12-11). To deploy, set `PRIVATE_KEY` and the nine pool terms listed above and run `forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast`. The script mines the CREATE2 salt for the `0x2a88` address bits.

<!-- three.ws:growth -->
## More from the same author

- [All repositories by nirholas](https://github.com/nirholas/nirholas#readme): the full catalog, grouped by topic
- [three.ws](https://three.ws): the platform for 3D AI agents with Solana wallets, a skill marketplace and x402 payments
- Questions or ideas: [open an issue](https://github.com/nirholas/reserve-stable/issues) or [start a discussion](https://github.com/nirholas/reserve-stable/discussions)

<!-- /three.ws:growth -->

<!-- nirholas:watermark -->

---

<p align="center">
  Built by <a href="https://github.com/nirholas"><b>nirholas</b></a> · <a href="https://x.com/nichxbt">@nichxbt</a> · <a href="https://github.com/nirholas">github.com/nirholas</a>
</p>

<!-- /nirholas:watermark -->
