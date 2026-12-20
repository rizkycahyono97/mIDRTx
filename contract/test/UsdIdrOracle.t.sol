// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {UsdIdrOracle} from "../src/UsdIdrOracle.sol";

contract UsdIdrOracleTest is Test {
    UsdIdrOracle internal oracle;

    address internal admin = makeAddr("admin");
    address internal relayer = makeAddr("relayer");
    address internal attacker = makeAddr("attacker");

    int256 internal constant INITIAL_PRICE = 16_000 * 1e8; // Rp. 16.000,00000000
    int256 internal constant MIN_PRICE = 10_000 * 1e8; // Rp. 10.000
    int256 internal constant MAX_PRICE = 30_000 * 1e8; // Rp. 30.000
    uint256 internal constant MAX_DEVIATION_BPS = 500; // 5.00% / 5 persen

    function setUp() public {
        vm.warp(1_700_000_000);
        oracle = new UsdIdrOracle(
            admin,
            relayer,
            INITIAL_PRICE,
            MIN_PRICE,
            MAX_PRICE,
            MAX_DEVIATION_BPS
        );
    }

    function test_InitialStateAndRoles() public view {
        assertEq(oracle.decimals(), 8);
        assertEq(oracle.minAllowedPrice(), MIN_PRICE);
        assertEq(oracle.maxAllowedPrice(), MAX_PRICE);
        assertEq(oracle.maxDeviationBps(), MAX_DEVIATION_BPS);

        assertTrue(oracle.hasRole(oracle.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(oracle.hasRole(oracle.ORACLE_UPDATER_ROLE(), relayer));
        assertFalse(oracle.hasRole(oracle.ORACLE_UPDATER_ROLE(), attacker));

        (
            uint80 roundId,
            int256 answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80 answeredInRound
        ) = oracle.latestRoundData();

        assertEq(roundId, 1);
        assertEq(answer, INITIAL_PRICE);
        assertEq(startedAt, 1_700_000_000);
        assertEq(updatedAt, 1_700_000_000);
        assertEq(answeredInRound, 1);
    }

    function test_RevertWhen_DeployWithInvalidParams() public {
        vm.expectRevert(UsdIdrOracle.ZeroAddress.selector);
        new UsdIdrOracle(
            address(0),
            relayer,
            INITIAL_PRICE,
            MIN_PRICE,
            MAX_PRICE,
            MAX_DEVIATION_BPS
        );

        vm.expectRevert(UsdIdrOracle.ZeroAddress.selector);
        new UsdIdrOracle(
            admin,
            address(0),
            INITIAL_PRICE,
            MIN_PRICE,
            MAX_PRICE,
            MAX_DEVIATION_BPS
        );

        vm.expectRevert(UsdIdrOracle.InvalidPriceBounds.selector);
        new UsdIdrOracle(
            admin,
            relayer,
            INITIAL_PRICE,
            MAX_PRICE,
            MAX_PRICE,
            MAX_DEVIATION_BPS
        );

        vm.expectRevert(UsdIdrOracle.InvalidPriceBounds.selector);
        new UsdIdrOracle(
            admin,
            relayer,
            INITIAL_PRICE,
            MAX_PRICE,
            MIN_PRICE,
            MAX_DEVIATION_BPS
        );

        vm.expectRevert(UsdIdrOracle.InvalidDeviationBps.selector);
        new UsdIdrOracle(
            admin,
            relayer,
            INITIAL_PRICE,
            MIN_PRICE,
            MAX_PRICE,
            0
        );

        vm.expectRevert(UsdIdrOracle.InvalidDeviationBps.selector);
        new UsdIdrOracle(
            admin,
            relayer,
            INITIAL_PRICE,
            MIN_PRICE,
            MAX_PRICE,
            5_001
        );

        vm.expectRevert(
            abi.encodeWithSelector(
                UsdIdrOracle.PriceOutOfBounds.selector,
                9_500 * 1e8
            )
        );
        new UsdIdrOracle(
            admin,
            relayer,
            9_500 * 1e8,
            MIN_PRICE,
            MAX_PRICE,
            500 //5%
        );
    }

    function test_RelayerUpdatesPriceWithinDeviation() public {
        int256 nextPrice = 16_400 * 1e8; // Naik +2.5% -> 16.400 IDR
        vm.warp(1_700_000_600);

        vm.expectEmit(true, true, false, true);
        emit UsdIdrOracle.PriceUpdated(2, nextPrice, 1_700_000_600, relayer);

        vm.prank(relayer);
        oracle.updatePrice(nextPrice);

        (uint80 roundId, int256 answer, , uint256 updatedAt, ) = oracle
            .latestRoundData();
        assertEq(roundId, 2);
        assertEq(answer, nextPrice);
        assertEq(updatedAt, 1_700_000_600);

        // Turun -3% dari 16.400 -> 15.908 IDR
        int256 lowerPrice = 15_908 * 1e8;
        vm.warp(1_700_001_200);

        vm.prank(relayer);
        oracle.updatePrice(lowerPrice);

        (roundId, answer, , updatedAt, ) = oracle.latestRoundData();
        assertEq(roundId, 3);
        assertEq(answer, lowerPrice);
        assertEq(updatedAt, 1_700_001_200);
    }

    function test_RevertWhen_UnauthorizedCallsUpdatePrice() public {
        bytes32 updaterRole = oracle.ORACLE_UPDATER_ROLE();

        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                attacker,
                updaterRole
            )
        );
        oracle.updatePrice(16_100 * 1e8);
    }

    function test_RevertWhen_CircuitBreakerTriggered() public {
        // dibawah batas Rp 10.000
        int256 tooLow = 9_999 * 1e8;
        vm.prank(relayer);
        vm.expectRevert(
            abi.encodeWithSelector(
                UsdIdrOracle.PriceOutOfBounds.selector,
                tooLow
            )
        );
        oracle.updatePrice(tooLow);

        int256 tooHigh = 30_001 * 1e8;
        vm.prank(relayer);
        vm.expectRevert(
            abi.encodeWithSelector(
                UsdIdrOracle.PriceOutOfBounds.selector,
                tooHigh
            )
        );
        oracle.updatePrice(tooHigh);
    }

    function test_RevertWhen_DeviationTooHigh() public {
        // naik dari 16.000 ke 17.000 == +6.25% (batas cuma 5%)
        int256 spikePrice = 17_000 * 1e8;

        vm.prank(relayer);
        vm.expectRevert(
            abi.encodeWithSelector(
                UsdIdrOracle.DeviationTooHigh.selector,
                INITIAL_PRICE,
                spikePrice,
                625
            )
        );
        oracle.updatePrice(spikePrice);
    }

    function test_EmergencySetPriceByAdminByPassesDeviation() public {
        // naik > 5%, contoh 18.500, hanya bisa diset oleh admin
        int256 emergencyPrice = 18_500 * 1e8;
        vm.warp(1_700_003_600);

        vm.prank(admin);
        oracle.emergencySetPrice(emergencyPrice);

        (uint80 roundId, int256 answer, , uint256 updatedAt, ) = oracle
            .latestRoundData();
        assertEq(roundId, 2);
        assertEq(answer, emergencyPrice);
        assertEq(updatedAt, 1_700_003_600);
    }

    function test_SetBoundsUpdatesRules() public {
        vm.prank(admin);
        oracle.setBounds(12_000 * 1e8, 25_000 * 1e8, 1_000); // Naikkan batas deviasi jadi 10%

        assertEq(oracle.minAllowedPrice(), 12_000 * 1e8);
        assertEq(oracle.maxAllowedPrice(), 25_000 * 1e8);
        assertEq(oracle.maxDeviationBps(), 1_000);

        // Sekarang lompatan +6.25% (17.000) berhasil karena batas baru 10%
        vm.prank(relayer);
        oracle.updatePrice(17_000 * 1e8);

        (, int256 answer, , , ) = oracle.latestRoundData();
        assertEq(answer, 17_000 * 1e8);
    }

    function testFuzz_UpdatePriceWithinDeviation(int256 deltaBps) public {
        deltaBps = bound(deltaBps, -500, 500);
        int256 newPrice = INITIAL_PRICE + (INITIAL_PRICE * deltaBps) / 10_000;

        vm.prank(relayer);
        oracle.updatePrice(newPrice);

        (, int256 answer, , , ) = oracle.latestRoundData();
        assertEq(answer, newPrice);
    }
}
