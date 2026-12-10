// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.26;

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";

import {ReserveStableHook} from "src/hooks/ReserveStableHook.sol";
import {DeployReserveStable} from "script/Deploy.s.sol";
import {ForgeTest} from "./utils/ForgeTest.sol";

/// @dev The deploy script must build the hook with the terms the deployer supplies, not with zeroes.
contract DeployScriptTest is ForgeTest {
    uint160 internal constant FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    DeployReserveStable internal script;

    function setUp() public {
        setUpForge();
        script = new DeployReserveStable();
    }

    function _setTerms() private {
        vm.setEnv("UNIT0", "1000000");
        vm.setEnv("UNIT1", "1000000000000000000");
        vm.setEnv("BASE_SPREAD_BPS", "4");
        vm.setEnv("MAX_SPREAD_BPS", "200");
        vm.setEnv("MAX_REBATE_BPS", "196");
        vm.setEnv("HALF_POINT_WAD", "250000000000000000");
        vm.setEnv("MIN_SIDE_BPS", "500");
        vm.setEnv("SHARE_NAME", "Reserve Stable LP");
        vm.setEnv("SHARE_SYMBOL", "RSTBL-LP");
    }

    /// @dev The terms read from the environment must construct a working hook carrying exactly those terms.
    function test_theScriptsTermsConstructAHook() public {
        _setTerms();
        DeployReserveStable.Terms memory t = script.termsFromEnv();

        ReserveStableHook hook = ReserveStableHook(
            deployHookTo(
                "src/hooks/ReserveStableHook.sol:ReserveStableHook",
                FLAGS,
                abi.encode(
                    address(manager),
                    t.unit0,
                    t.unit1,
                    t.baseSpreadBps,
                    t.maxSpreadBps,
                    t.maxRebateBps,
                    t.halfPointWad,
                    t.minSideBps,
                    t.shareName,
                    t.shareSymbol
                )
            )
        );

        assertEq(hook.unit0(), 1e6);
        assertEq(hook.unit1(), 1e18);
        assertEq(hook.baseSpreadBps(), 4);
        assertEq(hook.maxSpreadBps(), 200);
        assertEq(hook.maxRebateBps(), 196);
        assertEq(hook.halfPointWad(), 0.25e18);
        assertEq(hook.minSideBps(), 500);
        assertEq(hook.symbol(), "RSTBL-LP");
    }

    /// @dev A missing term must stop the deployment rather than fall back to zero.
    function test_aMissingTermStopsTheDeployment() public {
        _setTerms();
        vm.setEnv("MAX_SPREAD_BPS", "");
        vm.expectRevert();
        script.termsFromEnv();
    }
}
