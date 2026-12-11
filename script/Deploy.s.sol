// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "@uniswap/v4-periphery/test/shared/HookMiner.sol";

import {Chains} from "src/libraries/Chains.sol";
import {IHookMetadata} from "src/interfaces/IHookMetadata.sol";
import {ReserveStableHook} from "src/hooks/ReserveStableHook.sol";

/**
 * @title DeployReserveStable
 * @notice Deploys ReserveStable deterministically to any chain with a Uniswap v4 `PoolManager`.
 *
 * @dev A v4 hook only works at an address whose low fourteen bits spell out the callbacks it implements, so the
 * deployment starts by mining a CREATE2 salt. Mining against `Chains.CREATE2_DEPLOYER` makes the result
 * reproducible: anyone can re-run this script and derive the same address without trusting a published one.
 *
 * The address is not the same on every chain, because the hook takes its `PoolManager` as a constructor argument
 * and that changes the init code. What is guaranteed is that the address is a pure function of (source, compiler
 * settings, chain).
 *
 * Usage:
 *
 *   forge script script/Deploy.s.sol --rpc-url $RPC_URL                       # dry run, sends nothing
 *   forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast --verify  # for real
 *
 * Salt mining is a view loop that never reaches the chain, but it does consume script gas; some chains need
 * `--gas-limit 30000000000` or it fails with `EvmError: OutOfGas` inside the miner.
 *
 * Requires the pool terms in the environment (`UNIT0`, `UNIT1`, `BASE_SPREAD_BPS`, `MAX_SPREAD_BPS`,
 * `MAX_REBATE_BPS`, `HALF_POINT_WAD`, `MIN_SIDE_BPS`, `SHARE_NAME`, `SHARE_SYMBOL`; see `.env.example`) and
 * `PRIVATE_KEY` (or `--account` / `--ledger`). Re-running is safe: a hook already
 * deployed at its mined address is reported and skipped rather than redeployed.
 */
contract DeployReserveStable is Script {
    uint160 internal constant FLAGS = uint160(Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);

    /// @notice The terms that define the pool. They are read from the environment and cannot change afterwards.
    struct Terms {
        uint256 unit0;
        uint256 unit1;
        uint256 baseSpreadBps;
        uint256 maxSpreadBps;
        uint256 maxRebateBps;
        uint256 halfPointWad;
        uint256 minSideBps;
        string shareName;
        string shareSymbol;
    }

    /**
     * @notice Reads the pool's terms from the environment.
     * @dev `UNIT0` and `UNIT1` are `10 ** decimals` of each currency, `BASE_SPREAD_BPS`, `MAX_SPREAD_BPS` and
     * `MAX_REBATE_BPS` are in basis points, `HALF_POINT_WAD` is an 18-decimal fraction and `MIN_SIDE_BPS` is in basis
     * points. A missing variable reverts naming it, so a deployment can never fall back to zero.
     */
    function termsFromEnv() public view returns (Terms memory t) {
        return termsFromEnv("");
    }

    /**
     * @notice Reads the pool's terms from environment variables whose names start with `prefix`, for example
     * `TEST_UNIT0` for the prefix `TEST_`.
     * @dev The process environment is shared by every test that forge runs in parallel, so each test reads its own
     * prefixed names instead of racing the others on the unprefixed ones. A deployment uses the empty prefix.
     */
    function termsFromEnv(string memory prefix) public view returns (Terms memory t) {
        t.unit0 = vm.envUint(string.concat(prefix, "UNIT0"));
        t.unit1 = vm.envUint(string.concat(prefix, "UNIT1"));
        t.baseSpreadBps = vm.envUint(string.concat(prefix, "BASE_SPREAD_BPS"));
        t.maxSpreadBps = vm.envUint(string.concat(prefix, "MAX_SPREAD_BPS"));
        t.maxRebateBps = vm.envUint(string.concat(prefix, "MAX_REBATE_BPS"));
        t.halfPointWad = vm.envUint(string.concat(prefix, "HALF_POINT_WAD"));
        t.minSideBps = vm.envUint(string.concat(prefix, "MIN_SIDE_BPS"));
        t.shareName = vm.envString(string.concat(prefix, "SHARE_NAME"));
        t.shareSymbol = vm.envString(string.concat(prefix, "SHARE_SYMBOL"));
    }

    function run() external {
        IPoolManager manager = Chains.poolManager(block.chainid);
        require(address(manager) != address(0), "no Uniswap v4 PoolManager known for this chain");

        bytes memory creationCode = type(ReserveStableHook).creationCode;
        Terms memory t = termsFromEnv();
        bytes memory constructorArgs = abi.encode(
            manager, t.unit0, t.unit1, t.baseSpreadBps, t.maxSpreadBps, t.maxRebateBps, t.halfPointWad, t.minSideBps,
            t.shareName, t.shareSymbol
        );

        (address predicted, bytes32 salt) =
            HookMiner.find(Chains.CREATE2_DEPLOYER, FLAGS, creationCode, constructorArgs);

        console2.log("chain          ", block.chainid);
        console2.log("PoolManager    ", address(manager));
        console2.log("ReserveStable ", predicted);

        if (predicted.code.length > 0) {
            console2.log("already deployed; nothing to do");
            return;
        }

        vm.startBroadcast();
        ReserveStableHook hook = new ReserveStableHook{salt: salt}(
            manager, t.unit0, t.unit1, t.baseSpreadBps, t.maxSpreadBps, t.maxRebateBps, t.halfPointWad, t.minSideBps,
            t.shareName, t.shareSymbol
        );
        vm.stopBroadcast();

        require(address(hook) == predicted, "mined address did not match the deployment");
        // A hook that cannot say what it is defeats the point of the catalogue, so prove it answers before finishing.
        require(
            keccak256(bytes(IHookMetadata(address(hook)).hookName())) == keccak256(bytes("ReserveStable")),
            "deployed hook does not identify itself"
        );

        console2.log("deployed and verified self-description");
    }
}
