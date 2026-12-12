// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {MetaSeniorVaultPath1} from "./MetaSeniorVaultPath1.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title MetaSeniorVaultPath1OneToOne
/// @notice Path1 + fixed 1:1 USDe↔snrUSD on Berachain user deposit/redeem (H-01 mitigation).
/// @dev Bridge mint/burn still only changes supply; cooldown locks `rate = 1e18` and redeem pays `shares` (minus unstaking fee).
///      `totalAssets()` / `getVaultValue()` remain NAV for ops; not used for user share conversion.
contract MetaSeniorVaultPath1OneToOne is MetaSeniorVaultPath1 {
    using SafeERC20 for IERC20;

    uint256 private constant ONE_TO_ONE_RATE = 1e18;

    constructor() {
        _disableInitializers();
    }

    // ─── User flows (1:1) ───────────────────────────────────────────────────

    function deposit(uint256 assets, address receiver)
        public
        override
        nonReentrant
        whenNotPaused
        returns (uint256 shares)
    {
        if (!vaultOpenToPublic) {
            require(whitelistedUsers[msg.sender], "User not whitelisted for deposits");
            require(whitelistedUsers[receiver], "Receiver not whitelisted for deposits");
        }
        if (depositCap > 0) {
            require(totalAssets() + assets <= depositCap, "Deposit cap exceeded");
        }
        SafeERC20.safeTransferFrom(IERC20(asset()), msg.sender, address(this), assets);
        shares = assets;
        _mint(receiver, shares);
        return shares;
    }

    function mint(uint256 shares, address receiver)
        public
        override
        nonReentrant
        whenNotPaused
        returns (uint256 assets)
    {
        if (!vaultOpenToPublic) {
            require(whitelistedUsers[msg.sender], "User not whitelisted for deposits");
            require(whitelistedUsers[receiver], "Receiver not whitelisted for deposits");
        }
        if (depositCap > 0) {
            require(totalAssets() + shares <= depositCap, "Deposit cap exceeded");
        }
        assets = shares;
        SafeERC20.safeTransferFrom(IERC20(asset()), msg.sender, address(this), assets);
        _mint(receiver, shares);
        return assets;
    }

    function initiateCooldown(uint256 shares) external override whenNotPaused nonReentrant {
        if (!vaultOpenToPublic) {
            require(whitelistedUsers[msg.sender], "User not whitelisted");
        }
        require(shares > 0, "Shares must be > 0");
        require(balanceOf(msg.sender) >= shares, "Insufficient shares");
        require(
            !cooldowns[msg.sender].active || block.timestamp >= cooldowns[msg.sender].cooldownEnd,
            "Cooldown active"
        );

        cooldowns[msg.sender] = CooldownInfo({
            sharesToBurn: shares,
            rate: ONE_TO_ONE_RATE,
            cooldownEnd: block.timestamp + COOLDOWN_PERIOD,
            active: true
        });
        emit CooldownInitiated(msg.sender, shares, ONE_TO_ONE_RATE, cooldowns[msg.sender].cooldownEnd);
    }

    function redeem(uint256 shares, address receiver, address owner)
        public
        override
        nonReentrant
        whenNotPaused
        returns (uint256 assets)
    {
        if (!vaultOpenToPublic) {
            require(whitelistedUsers[owner], "Owner not whitelisted for redeems");
            require(whitelistedUsers[receiver], "Receiver not whitelisted for redeems");
        }
        CooldownInfo memory cooldown = cooldowns[owner];
        require(cooldown.active, "No active cooldown");
        require(block.timestamp >= cooldown.cooldownEnd, "Cooldown not ended");
        require(shares <= cooldown.sharesToBurn, "Exceeds cooldown shares");

        uint256 assetsBeforeFee = shares;
        uint256 fee = (assetsBeforeFee * unstakingFeeBps) / BPS_DENOMINATOR;
        assets = assetsBeforeFee - fee;

        _withdraw(_msgSender(), receiver, owner, assets, shares);

        if (fee > 0) {
            IERC20(asset()).safeTransfer(feeAddress, fee);
        }
        delete cooldowns[owner];
        return assets;
    }

    // ─── ERC-4626 previews (1:1; fee on redeem only) ──────────────────────────

    function previewDeposit(uint256 assets) public pure override returns (uint256) {
        return assets;
    }

    function previewMint(uint256 shares) public pure override returns (uint256) {
        return shares;
    }

    function previewRedeem(uint256 shares) public view override returns (uint256) {
        uint256 fee = (shares * unstakingFeeBps) / BPS_DENOMINATOR;
        return shares - fee;
    }

    function previewWithdraw(uint256) public pure override returns (uint256) {
        revert("Use initiateCooldown then redeem");
    }

    function convertToShares(uint256 assets) public pure override returns (uint256) {
        return assets;
    }

    function convertToAssets(uint256 shares) public pure override returns (uint256) {
        return shares;
    }
}