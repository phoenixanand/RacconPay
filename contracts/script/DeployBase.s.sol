// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

import {ReceiptNFT} from "../ReceiptNFT.sol";
import {BatchPayout} from "../BatchPayout.sol";
import {MultiSigPayout} from "../MultiSigPayout.sol";
import {VestingStreamV2} from "../VestingStreamV2.sol";
import {VestingStreamV2Yield} from "../VestingStreamV2Yield.sol";
import {MilestoneEscrow} from "../MilestoneEscrow.sol";
import {BillSplitter} from "../BillSplitter.sol";

/**
 * @notice Deploys the full RacconPay contract set to Base Mainnet (chain 8453).
 *
 * Contracts (same versions the app uses on Arc):
 *   ReceiptNFT, BatchPayout, MultiSigPayout, VestingStreamV2, VestingStreamV2Yield,
 *   MilestoneEscrow (USDC + EURC), BillSplitter.
 * VestingStream v1 is not deployed: the app keeps it only for old Arc streams.
 *
 * None of these contracts has an owner or admin, so there is no ownership to transfer.
 *
 * Required env vars:
 *   BASE_YIELD_VAULT  ERC-4626 vault whose asset() is Base USDC
 *                     (Aave V3 USDC static aToken / stata wrapper on Base). Verify it on-chain first.
 * Optional env vars (defaults are Circle's Base Mainnet tokens):
 *   BASE_USDC         default 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913
 *   BASE_EURC         default 0x60a3E35Cc302bFA44Cb288Bc5a4F316Fdb1adb42
 *
 * The script checks token symbols, decimals and the vault asset before deploying,
 * and checks all wiring afterwards. Any mismatch reverts the whole run.
 *
 * Dry run (no key, no broadcast):
 *   FOUNDRY_PROFILE=base forge script contracts/script/DeployBase.s.sol:DeployBase \
 *     --rpc-url base --sender <DEPLOYER_ADDRESS>
 * Deploy:
 *   FOUNDRY_PROFILE=base forge script contracts/script/DeployBase.s.sol:DeployBase \
 *     --rpc-url base --account <KEYSTORE_NAME> --broadcast \
 *     --verify --etherscan-api-key $BASESCAN_API_KEY
 */
contract DeployBase is Script {
    uint256 constant BASE_CHAIN_ID = 8453;

    struct Deployed {
        address receiptNFT;
        address batchPayout;
        address multiSig;
        address vestingV2;
        address vestingYield;
        address escrow;
        address billSplitter;
    }

    function run() external returns (Deployed memory d) {
        require(block.chainid == BASE_CHAIN_ID, "not Base Mainnet");

        address usdc  = vm.envOr("BASE_USDC", address(0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913));
        address eurc  = vm.envOr("BASE_EURC", address(0x60a3E35Cc302bFA44Cb288Bc5a4F316Fdb1adb42));
        address vault = vm.envAddress("BASE_YIELD_VAULT");

        _checkToken(usdc, "USDC");
        _checkToken(eurc, "EURC");
        require(vault.code.length > 0, "vault has no code");
        require(IERC4626(vault).asset() == usdc, "vault asset is not USDC");

        vm.startBroadcast();
        address deployer = msg.sender;

        // ReceiptNFT and BatchPayout point at each other: predict BatchPayout's address first.
        uint64 nonce = vm.getNonce(deployer);
        address predictedBatch = vm.computeCreateAddress(deployer, nonce + 1);

        ReceiptNFT receipt = new ReceiptNFT(predictedBatch);
        BatchPayout batch  = new BatchPayout(usdc, address(receipt));
        MultiSigPayout ms  = new MultiSigPayout(usdc, address(batch));
        VestingStreamV2 v2 = new VestingStreamV2(usdc);
        VestingStreamV2Yield vy = new VestingStreamV2Yield(usdc, vault);
        MilestoneEscrow esc = new MilestoneEscrow(usdc, eurc);
        BillSplitter bs = new BillSplitter(usdc);

        vm.stopBroadcast();

        // Wiring checks.
        require(address(batch) == predictedBatch, "BatchPayout address mismatch");
        require(receipt.minter() == address(batch), "ReceiptNFT minter mismatch");
        require(address(batch.receiptNFT()) == address(receipt), "BatchPayout receiptNFT mismatch");
        require(address(batch.usdc()) == usdc, "BatchPayout usdc mismatch");
        require(address(ms.batchPayout()) == address(batch), "MultiSig batchPayout mismatch");
        require(address(ms.usdc()) == usdc, "MultiSig usdc mismatch");
        require(address(v2.usdc()) == usdc, "VestingV2 usdc mismatch");
        require(address(vy.usdc()) == usdc && address(vy.vault()) == vault, "VestingYield wiring mismatch");
        require(esc.usdc() == usdc && esc.eurc() == eurc, "Escrow token mismatch");
        require(address(bs.usdc()) == usdc, "BillSplitter usdc mismatch");

        d = Deployed(
            address(receipt), address(batch), address(ms), address(v2), address(vy), address(esc), address(bs)
        );

        console.log("Base Mainnet deployment (chain 8453)");
        console.log("ReceiptNFT:          ", d.receiptNFT);
        console.log("BatchPayout:         ", d.batchPayout);
        console.log("MultiSigPayout:      ", d.multiSig);
        console.log("VestingStreamV2:     ", d.vestingV2);
        console.log("VestingStreamV2Yield:", d.vestingYield);
        console.log("MilestoneEscrow:     ", d.escrow);
        console.log("BillSplitter:        ", d.billSplitter);
        console.log("Yield vault:         ", vault);
    }

    function _checkToken(address token, string memory symbol) internal view {
        require(token.code.length > 0, string.concat(symbol, " has no code"));
        require(
            keccak256(bytes(IERC20Metadata(token).symbol())) == keccak256(bytes(symbol)),
            string.concat(symbol, " symbol mismatch")
        );
        require(IERC20Metadata(token).decimals() == 6, string.concat(symbol, " decimals not 6"));
    }
}
