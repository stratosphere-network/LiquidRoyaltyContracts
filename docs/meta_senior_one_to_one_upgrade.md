# Meta Senior Path1OneToOne (Berachain H-01 mitigation)

## Summary

Upgrade live Path1 proxy to `MetaSeniorVaultPath1OneToOne`: **user deposit/mint and cooldown/redeem use fixed 1:1 USDe↔snrUSD**, matching Base. The existing **0.3% unstaking fee** (`unstakingFeeBps = 30`) is unchanged: gross redemption is `1 USDe` per share, then fee is deducted (`previewRedeem(1e18) = 997000000000000000`).

`getVaultValue()` / `totalAssets()` remain on-chain NAV for operations; they are not used for user share conversion.

## Live targets

| Item | Value |
|------|--------|
| Proxy (snrUSD) | `0xC38421E5577250EBa177Bc5bC832E747bea13Ee0` |
| Current impl (Path1) | `0x73Bc7aD5F8cA395DD43697241f382e3F3FF74e60` |
| Admin Safe | `0xd60c3A29Fbe444cF9d3AA240F4a9263BC83bde61` |

Proxy is already Path1-initialized — use **empty** upgrade bytes:

```text
upgradeToAndCall(<new Path1OneToOne impl>, "")
```

## Safe transaction artifact

Prepared JSON (placeholder implementation `0x000…dEaD` until Alan approves deploy):

`script/output/meta_senior_one_to_one_safe_upgrade.json`

Generate locally:

```bash
forge script script/PrepareMetaSeniorOneToOneUpgrade.s.sol --rpc-url https://berachain.drpc.org
```

## Tests

```bash
forge test --match-contract MetaSenior -vv
```

Fork suite includes H-01 bridge burn/mint path, upgrade preservation, and explicit `previewRedeem(1e18) == 997e15` / one-share redeem assertions.

## Storage

`MetaSeniorVaultPath1OneToOne` adds no new storage slots beyond `MetaSeniorVaultPath1`.