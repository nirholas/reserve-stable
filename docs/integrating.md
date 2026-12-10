# Integrating ReserveStable

## From Solidity

```solidity
import {ReserveStableHook} from "reserve-stable/src/hooks/ReserveStableHook.sol";
import {BaseCustomAccounting} from "uniswap-hooks/base/BaseCustomAccounting.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

// The hook is deployed at a CREATE2 address ending in 0x2a88. Constructor, in order:
// (poolManager, unit0, unit1, baseSpreadBps, maxSpreadBps, maxRebateBps, halfPointWad, minSideBps, shareName, shareSymbol)

PoolKey memory key = PoolKey({
    currency0: currencyA,          // must sort below currency1
    currency1: currencyB,
    fee: 0,
    tickSpacing: 60,
    hooks: IHooks(address(hook))
});

poolManager.initialize(key, startingSqrtPriceX96);   // binds this pool to the hook

// Liquidity goes through the hook, not the PoolManager. Approve both tokens to the hook first.
hook.addLiquidity(BaseCustomAccounting.AddLiquidityParams({
    amount0Desired: amount0, amount1Desired: amount1,
    amount0Min: 0, amount1Min: 0,
    deadline: block.timestamp + 1,
    tickLower: 0, tickUpper: 0, userInputSalt: bytes32(0)
}));
```

Reading prices: `hook.quote(zeroForOne, exactInput, amount)` returns the unspecified amount with the spread or rebate applied, `hook.adjustmentBps(zeroForOne)` is the marginal adjustment (negative means a rebate), `hook.stabilityFund()` is the rebate budget in normalized units, and `hook.normalizedReserves()` and `hook.reserves()` give the pool balances. Each swap emits `Priced(zeroForOne, adjustmentBps, fundAfter)`.

## From TypeScript

`@hookforge/sdk` is not published to npm. Build it from a clone of [HookForge](https://github.com/nirholas/hookforge) (`npm run build -w @hookforge/registry -w @hookforge/sdk`).

```ts
import {getHook, hookAddress, poolKeyFor, poolId} from "@hookforge/sdk";

const hook = getHook("reserve-stable");
const address = hookAddress("reserve-stable", 8453);              // Base
const key = poolKeyFor({
  hook: address,
  currencyA: TOKEN_A,
  currencyB: TOKEN_B,
  tickSpacing: 60,
});
console.log(poolId(key));
```

## Identifying the hook from an address

Any caller holding only a hook address can find out what it is, without a registry:

```solidity
IHookMetadata(hookAddress).hookName();   // "ReserveStable"
IHookMetadata(hookAddress).specURI();    // points at hook.json
```

The permission bits are in the address itself, so a caller can also decode what the hook participates in with no call at all:

```ts
import {permissionsOf} from "@hookforge/sdk";
permissionsOf(address);
```

## Things that will bite you

- **Liquidity only through the hook.** Adding or removing liquidity through the `PoolManager` reverts `LiquidityOnlyViaHook`. The hook is itself the ERC-20 share token.
- **One pool per deployment.** A second `initialize` with the hook reverts `AlreadyInitialized`.
- **Pegged pairs only.** The pool treats both assets as interchangeable.
- **Deterministic addresses are not deployments.** An address published before a deploy is where the hook *will* be. There is no code at it until the deploy runs.

More at https://reserve-stable.pages.dev.
