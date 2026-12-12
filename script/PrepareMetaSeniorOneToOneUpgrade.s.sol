// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script, console2} from "forge-std/Script.sol";
import {MetaSeniorVaultPath1OneToOne} from "../src/concrete/MetaSeniorVaultPath1OneToOne.sol";

/// @notice Prints Berachain admin Safe calldata for Path1 → Path1OneToOne upgrade (no broadcast).
contract PrepareMetaSeniorOneToOneUpgrade is Script {
    address internal constant LIVE_PROXY = 0xC38421E5577250EBa177Bc5bC832E747bea13Ee0;
    address internal constant ADMIN_SAFE = 0xd60c3A29Fbe444cF9d3AA240F4a9263BC83bde61;

    /// @dev Alan fills this after an approved implementation deploy; NOT deployed by this script.
    address internal constant PLACEHOLDER_IMPLEMENTATION =
        0x000000000000000000000000000000000000dEaD;

    function run() external {
        address simulated = address(new MetaSeniorVaultPath1OneToOne());
        console2.log("=== Meta Senior Path1OneToOne upgrade (prepare-only) ===");
        console2.log("chainId", block.chainid);
        console2.log("proxy", LIVE_PROXY);
        console2.log("admin Safe", ADMIN_SAFE);
        console2.log("simulatedImpl (fork/local only)", simulated);
        console2.log("PLACEHOLDER impl for Safe JSON", PLACEHOLDER_IMPLEMENTATION);
        console2.log("");
        console2.log("Live proxy is already Path1; use empty initializer bytes:");
        console2.log("  upgradeToAndCall(newImpl, \"\")");
        bytes memory empty = "";
        bytes memory calldataFull =
            abi.encodeWithSelector(bytes4(keccak256("upgradeToAndCall(address,bytes)")), PLACEHOLDER_IMPLEMENTATION, empty);
        console2.log("upgradeToAndCall calldata (placeholder impl):");
        console2.logBytes(calldataFull);

        string memory json = string.concat(
            "{\n",
            '  "meta": {\n',
            '    "description": "Berachain Meta snrUSD H-01 fix: fixed 1:1 deposit/redeem (Path1OneToOne)",\n',
            '    "chainId": 80094,\n',
            '    "safe": "', vm.toString(ADMIN_SAFE), '",\n',
            '    "proxy": "', vm.toString(LIVE_PROXY), '",\n',
            '    "note": "PLACEHOLDER_IMPLEMENTATION must be replaced after Alan-approved deploy; do not execute from this agent run."\n',
            "  },\n",
            '  "transactions": [\n',
            "    {\n",
            '      "to": "', vm.toString(LIVE_PROXY), '",\n',
            '      "value": "0",\n',
            '      "data": "', vm.toString(calldataFull), '",\n',
            '      "decoded": {\n',
            '        "function": "upgradeToAndCall(address,bytes)",\n',
            '        "args": {\n',
            '          "newImplementation": "', vm.toString(PLACEHOLDER_IMPLEMENTATION), '",\n',
            '          "data": "0x"\n',
            "        }\n",
            "      }\n",
            "    }\n",
            "  ]\n",
            "}\n"
        );
        vm.writeFile("script/output/meta_senior_one_to_one_safe_upgrade.json", json);
        console2.log("");
        console2.log("Wrote script/output/meta_senior_one_to_one_safe_upgrade.json");
    }
}