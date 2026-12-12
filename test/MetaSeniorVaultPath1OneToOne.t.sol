// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {MetaSeniorVault} from "../src/concrete/MetaSeniorVault.sol";
import {MetaSeniorVaultPath1} from "../src/concrete/MetaSeniorVaultPath1.sol";
import {MetaSeniorVaultPath1OneToOne} from "../src/concrete/MetaSeniorVaultPath1OneToOne.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

contract MetaSeniorVaultPath1OneToOneTest is Test {
    MockERC20 internal usde;
    MetaSeniorVaultPath1OneToOne internal vault;
    address internal constant ADMIN = address(0xA11CE);
    address internal constant POOL = address(0xC0CC);
    address internal constant USER = address(0x1001);

    uint256 internal constant ONE_SHARE = 1e18;
    uint256 internal constant NET_ONE_SHARE = 997_000_000_000_000_000;

    function setUp() public {
        usde = new MockERC20("USDe", "USDe", 18);
        MetaSeniorVault baseImpl = new MetaSeniorVault();
        bytes memory init = abi.encodeCall(
            MetaSeniorVault.initialize,
            (address(usde), address(0xB0B), ADMIN, "Senior Vault Master", "snrUSD", 30)
        );
        vm.prank(ADMIN);
        ERC1967Proxy proxy = new ERC1967Proxy(address(baseImpl), init);
        MetaSeniorVaultPath1 path1Impl = new MetaSeniorVaultPath1();
        vm.prank(ADMIN);
        MetaSeniorVault(address(proxy)).upgradeToAndCall(
            address(path1Impl), abi.encodeWithSelector(MetaSeniorVaultPath1.initializePath1.selector)
        );
        MetaSeniorVaultPath1OneToOne oneToOne = new MetaSeniorVaultPath1OneToOne();
        vm.prank(ADMIN);
        MetaSeniorVault(address(proxy)).upgradeToAndCall(address(oneToOne), "");
        vault = MetaSeniorVaultPath1OneToOne(address(proxy));

        vm.prank(ADMIN);
        vault.grantMintAndBurnRoles(POOL);
        usde.mint(USER, 1_000_000e18);
        assertEq(vault.unstakingFeeBps(), 30);
        assertEq(vault.previewRedeem(ONE_SHARE), NET_ONE_SHARE);
    }

    function test_previewRedeem_oneShare_matchesBase997e18() public view {
        assertEq(vault.previewRedeem(ONE_SHARE), NET_ONE_SHARE);
    }

    function test_redeem_oneShare_pays997e18Usde() public {
        usde.mint(USER, ONE_SHARE);
        vm.startPrank(USER);
        usde.approve(address(vault), ONE_SHARE);
        vault.deposit(ONE_SHARE, USER);
        vault.initiateCooldown(ONE_SHARE);
        vm.warp(block.timestamp + 7 days + 1);
        uint256 feeBefore = usde.balanceOf(vault.feeAddress());
        uint256 out = vault.redeem(ONE_SHARE, USER, USER);
        vm.stopPrank();
        assertEq(out, NET_ONE_SHARE);
        assertEq(usde.balanceOf(vault.feeAddress()) - feeBefore, ONE_SHARE - NET_ONE_SHARE);
    }

    function test_depositMintBurn_navUnchanged_oneToOneDeposit() public {
        usde.mint(address(vault), 1000e18);
        uint256 nav = vault.getVaultValue();

        vm.prank(POOL);
        vault.mint(USER, 500e18);
        assertEq(vault.getVaultValue(), nav);

        vm.startPrank(USER);
        usde.approve(address(vault), 100e18);
        assertEq(vault.deposit(100e18, USER), 100e18);
        vm.stopPrank();
    }

    function test_cooldownRateFixed_oneToOneRedeem() public {
        vm.startPrank(USER);
        usde.approve(address(vault), 1000e18);
        vault.deposit(1000e18, USER);
        vault.initiateCooldown(1000e18);
        vm.stopPrank();

        MetaSeniorVault.CooldownInfo memory cd = vault.getCooldown(USER);
        assertEq(cd.rate, 1e18);

        vm.warp(block.timestamp + 7 days + 1);
        vm.prank(USER);
        uint256 out = vault.redeem(1000e18, USER, USER);
        assertEq(out, 1000e18 - (1000e18 * 30 / 10_000));
        assertEq(vault.previewRedeem(ONE_SHARE), NET_ONE_SHARE);
    }
}