// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Test, console2} from "forge-std/Test.sol";
import {MetaSeniorVault} from "../src/concrete/MetaSeniorVault.sol";
import {MetaSeniorVaultPath1} from "../src/concrete/MetaSeniorVaultPath1.sol";
import {MetaSeniorVaultPath1OneToOne} from "../src/concrete/MetaSeniorVaultPath1OneToOne.sol";
import {ISubVault} from "../src/interfaces/ISubVault.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

interface IUUPSUpgradeable {
    function upgradeToAndCall(address newImplementation, bytes memory data) external payable;
}

/// @notice Berachain mainnet fork: H-01 path, 1:1 upgrade, Safe-style upgrade simulation.
contract MetaSeniorOneToOneForkTest is Test {
    address internal constant PROXY = 0xC38421E5577250EBa177Bc5bC832E747bea13Ee0;
    address internal constant ADMIN = 0xd60c3A29Fbe444cF9d3AA240F4a9263BC83bde61;
    address internal constant LIVE_IMPL = 0x73Bc7aD5F8cA395DD43697241f382e3F3FF74e60;
    address internal constant FEE = 0x23FD5F6e2B07970c9B00D1da8E85c201711B7b74;

    address internal constant ATTACKER = address(0xA771E);
    address internal constant BURN_VICTIM = address(0xBEEF);
    address internal constant MOCK_POOL = address(0xCC1F0001);

    uint256 internal constant ONE_SHARE = 1e18;
    uint256 internal constant NET_ONE_SHARE = 997_000_000_000_000_000;
    uint256 internal constant COOLDOWN = 7 days;
    uint256 internal constant FEE_BPS = 30;

    function setUp() public {
        vm.createSelectFork("https://berachain.drpc.org");
        assertEq(_readImpl(), LIVE_IMPL);
    }

    function _readImpl() internal view returns (address) {
        bytes32 slot = bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
        return address(uint160(uint256(vm.load(PROXY, slot))));
    }

    /// @dev Mark-to-market sub-vault shares via ERC-4626 (ignores `isStable` bookkeeping flag).
    function _economicVaultValue() internal view returns (uint256) {
        MetaSeniorVault v = MetaSeniorVault(PROXY);
        uint256 usdeBalance = IERC20(v.asset()).balanceOf(PROXY);
        address[] memory subs = v.getSubVaultList();
        for (uint256 i = 0; i < subs.length; i++) {
            address sub = subs[i];
            (, bool whitelisted) = MetaSeniorVault(PROXY).subVaultConfigs(sub);
            if (!whitelisted) continue;
            uint256 shares = IERC20(sub).balanceOf(PROXY);
            if (shares == 0) continue;
            uint256 ts = IERC20(sub).totalSupply();
            if (ts == 0) continue;
            usdeBalance += Math.mulDiv(shares, ISubVault(sub).totalAssets(), ts);
        }
        return usdeBalance;
    }

    function _grantPoolRoles() internal {
        MetaSeniorVaultPath1 vault = MetaSeniorVaultPath1(PROXY);
        if (!vault.hasRole(vault.MINTER_ROLE(), MOCK_POOL)) {
            vm.prank(ADMIN);
            vault.grantMintAndBurnRoles(MOCK_POOL);
        }
    }

    function _upgradeToOneToOne() internal returns (MetaSeniorVaultPath1OneToOne) {
        address impl = address(new MetaSeniorVaultPath1OneToOne());
        vm.prank(ADMIN);
        IUUPSUpgradeable(PROXY).upgradeToAndCall(impl, "");
        return MetaSeniorVaultPath1OneToOne(PROXY);
    }

    function _simulateBridgeBurn(uint256 burnShares) internal {
        deal(PROXY, BURN_VICTIM, burnShares);
        vm.prank(MOCK_POOL);
        MetaSeniorVaultPath1(PROXY).burn(BURN_VICTIM, burnShares);
    }

    function test_fork_live_navMetrics_and_feeBps() public view {
        MetaSeniorVault v = MetaSeniorVault(PROXY);
        assertEq(v.unstakingFeeBps(), FEE_BPS);
        uint256 supply = v.totalSupply();
        uint256 reported = v.totalAssets();
        uint256 pps = supply > 0 ? (reported * ONE_SHARE) / supply : ONE_SHARE;
        console2.log("totalSupply", supply);
        console2.log("totalAssets(reported NAV)", reported);
        console2.log("reported PPS 1e18 scale", pps);
        console2.log("economic vault value", _economicVaultValue());
        console2.log("economic PPS", ( _economicVaultValue() * ONE_SHARE) / supply);
        assertGt(supply, 0);
    }

    function test_fork_h01_preUpgrade_inflatedCooldownRate() public {
        _grantPoolRoles();
        MetaSeniorVault vault = MetaSeniorVault(PROXY);
        uint256 supplyBefore = vault.totalSupply();
        uint256 assetsBefore = vault.getVaultValue();

        uint256 burnAmount = supplyBefore / 20;
        _simulateBridgeBurn(burnAmount);

        uint256 supplyAfter = vault.totalSupply();
        assertLt(supplyAfter, supplyBefore);
        assertEq(vault.getVaultValue(), assetsBefore);

        uint256 inflatedRate = (vault.getVaultValue() * ONE_SHARE) / supplyAfter;
        console2.log("inflated cooldown rate 1e18", inflatedRate);
        assertGt(inflatedRate, ONE_SHARE + 1e15);

        deal(vault.asset(), ATTACKER, 100_000e18);
        vm.startPrank(ATTACKER);
        IERC20(vault.asset()).approve(PROXY, 100_000e18);
        uint256 shares = vault.deposit(100_000e18, ATTACKER);
        vault.initiateCooldown(shares);
        vm.stopPrank();

        MetaSeniorVault.CooldownInfo memory cd = vault.getCooldown(ATTACKER);
        assertGt(cd.rate, ONE_SHARE);
        assertApproxEqAbs(cd.rate, inflatedRate, 1e12);

        uint256 gross = shares * cd.rate / ONE_SHARE;
        uint256 fee = gross * FEE_BPS / 10_000;
        uint256 payoutPre = gross - fee;
        console2.log("pre-upgrade shares minted for 100k USDe", shares);
        console2.log("pre-upgrade redeem payout USDe", payoutPre);
        assertGt(payoutPre, shares * NET_ONE_SHARE / ONE_SHARE);
    }

    function test_fork_h01_postUpgrade_cooldownRateIsOneToOne() public {
        _grantPoolRoles();
        MetaSeniorVaultPath1OneToOne vault = _upgradeToOneToOne();
        assertEq(vault.unstakingFeeBps(), FEE_BPS);
        assertEq(vault.previewRedeem(ONE_SHARE), NET_ONE_SHARE);

        _simulateBridgeBurn(vault.totalSupply() / 20);

        deal(vault.asset(), ATTACKER, 100_000e18);
        vm.startPrank(ATTACKER);
        IERC20(vault.asset()).approve(PROXY, 100_000e18);
        vault.deposit(100_000e18, ATTACKER);
        vault.initiateCooldown(100_000e18);
        vm.stopPrank();

        assertEq(vault.getCooldown(ATTACKER).rate, ONE_SHARE);

        vm.warp(block.timestamp + COOLDOWN + 1);
        uint256 feeBalBefore = IERC20(vault.asset()).balanceOf(FEE);
        uint256 usdeBefore = IERC20(vault.asset()).balanceOf(ATTACKER);
        vm.prank(ATTACKER);
        uint256 paid = vault.redeem(100_000e18, ATTACKER, ATTACKER);
        uint256 expected = 100_000e18 - (100_000e18 * FEE_BPS / 10_000);
        assertEq(paid, expected);
        assertEq(IERC20(vault.asset()).balanceOf(ATTACKER) - usdeBefore, paid);
        assertEq(IERC20(vault.asset()).balanceOf(FEE) - feeBalBefore, 100_000e18 - paid);
        assertLe(paid, 100_000e18);
    }

    function test_fork_h01_postUpgrade_bridgeRoundTrip_redeemNotAbovePar() public {
        _grantPoolRoles();
        MetaSeniorVaultPath1OneToOne vault = _upgradeToOneToOne();

        deal(vault.asset(), ATTACKER, 100_000e18);
        vm.startPrank(ATTACKER);
        IERC20(vault.asset()).approve(PROXY, 100_000e18);
        vault.deposit(100_000e18, ATTACKER);
        vault.initiateCooldown(50_000e18);
        vm.stopPrank();

        vm.prank(MOCK_POOL);
        vault.burn(ATTACKER, 50_000e18);
        vm.prank(MOCK_POOL);
        vault.mint(ATTACKER, 50_000e18);

        assertEq(vault.getCooldown(ATTACKER).rate, ONE_SHARE);
        assertEq(vault.previewRedeem(ONE_SHARE), NET_ONE_SHARE);

        vm.warp(block.timestamp + COOLDOWN + 1);
        vm.prank(ATTACKER);
        uint256 paid = vault.redeem(50_000e18, ATTACKER, ATTACKER);
        assertEq(paid, 50_000e18 - (50_000e18 * FEE_BPS / 10_000));
    }

    function test_fork_upgrade_preservesStorageRolesAndActiveCooldown() public {
        _grantPoolRoles();
        MetaSeniorVault before = MetaSeniorVault(PROXY);
        bytes32 slot0 = vm.load(PROXY, bytes32(uint256(0)));
        bytes32 slot3 = vm.load(PROXY, bytes32(uint256(3)));
        bytes32 slot5 = vm.load(PROXY, bytes32(uint256(5)));

        uint256 supply = before.totalSupply();
        uint256 assets = before.totalAssets();
        uint256 feeBps = before.unstakingFeeBps();

        deal(PROXY, ATTACKER, 1000e18);
        vm.prank(ATTACKER);
        before.initiateCooldown(1000e18);
        MetaSeniorVault.CooldownInfo memory cdBefore = before.getCooldown(ATTACKER);

        assertTrue(MetaSeniorVaultPath1(PROXY).hasRole(MetaSeniorVaultPath1(PROXY).MINTER_ROLE(), MOCK_POOL));

        MetaSeniorVaultPath1OneToOne afterVault = _upgradeToOneToOne();

        assertEq(afterVault.totalSupply(), supply);
        assertEq(afterVault.totalAssets(), assets);
        assertEq(afterVault.feeAddress(), FEE);
        assertEq(afterVault.unstakingFeeBps(), feeBps);
        assertEq(afterVault.unstakingFeeBps(), FEE_BPS);
        assertEq(afterVault.previewRedeem(ONE_SHARE), NET_ONE_SHARE);
        assertTrue(afterVault.vaultOpenToPublic());
        assertEq(vm.load(PROXY, bytes32(uint256(0))), slot0);
        assertEq(vm.load(PROXY, bytes32(uint256(3))), slot3);
        assertEq(vm.load(PROXY, bytes32(uint256(5))), slot5);
        assertTrue(afterVault.hasRole(afterVault.MINTER_ROLE(), MOCK_POOL));

        MetaSeniorVault.CooldownInfo memory cdAfter = afterVault.getCooldown(ATTACKER);
        assertEq(cdAfter.sharesToBurn, cdBefore.sharesToBurn);
        assertEq(cdAfter.cooldownEnd, cdBefore.cooldownEnd);
        assertEq(cdAfter.active, cdBefore.active);
    }

    function test_fork_safeUpgrade_simulation_then_oneShareRedeem() public {
        bytes32 slot0Before = vm.load(PROXY, bytes32(uint256(0)));
        uint256 supplyBefore = MetaSeniorVault(PROXY).totalSupply();

        MetaSeniorVaultPath1OneToOne vault = _upgradeToOneToOne();

        assertEq(MetaSeniorVault(PROXY).totalSupply(), supplyBefore);
        assertEq(vm.load(PROXY, bytes32(uint256(0))), slot0Before);
        assertEq(vault.previewRedeem(ONE_SHARE), NET_ONE_SHARE);

        deal(vault.asset(), ATTACKER, ONE_SHARE);
        vm.startPrank(ATTACKER);
        IERC20(vault.asset()).approve(PROXY, ONE_SHARE);
        vault.deposit(ONE_SHARE, ATTACKER);
        vault.initiateCooldown(ONE_SHARE);
        vm.warp(block.timestamp + COOLDOWN + 1);
        uint256 paid = vault.redeem(ONE_SHARE, ATTACKER, ATTACKER);
        vm.stopPrank();
        assertEq(paid, NET_ONE_SHARE);
    }

    function test_fork_depositAndRedeem_oneToOneMinusFee() public {
        MetaSeniorVaultPath1OneToOne vault = _upgradeToOneToOne();
        address usde = vault.asset();
        deal(usde, ATTACKER, 1000e18);

        vm.startPrank(ATTACKER);
        IERC20(usde).approve(PROXY, 1000e18);
        uint256 shares = vault.deposit(1000e18, ATTACKER);
        assertEq(shares, 1000e18);
        assertEq(vault.previewRedeem(ONE_SHARE), NET_ONE_SHARE);

        vault.initiateCooldown(1000e18);
        vm.warp(block.timestamp + COOLDOWN + 1);
        uint256 paid = vault.redeem(1000e18, ATTACKER, ATTACKER);
        assertEq(paid, 1000e18 - (1000e18 * FEE_BPS / 10_000));
        vm.stopPrank();
    }

    function test_fork_underlyingPpsBelowPar_safetySnapshot() public view {
        MetaSeniorVault v = MetaSeniorVault(PROXY);
        uint256 supply = v.totalSupply();
        uint256 economic = _economicVaultValue();
        uint256 economicPps = (economic * ONE_SHARE) / supply;
        uint256 reportedPps = (v.getVaultValue() * ONE_SHARE) / supply;
        console2.log("reported PPS", reportedPps);
        console2.log("economic PPS (4626 mark)", economicPps);
        console2.log("shortfall vs 1:1 bps", 10_000 - (economicPps * 10_000 / ONE_SHARE));
        assertLt(economicPps, ONE_SHARE);
    }
}