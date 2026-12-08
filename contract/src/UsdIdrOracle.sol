// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

contract UsdIdrOracle is AccessControl {
    bytes32 public constant ORACLE_UPDATER_ROLE =
        keccak256("ORACLE_UPDATER_ROLE");

    uint256 public constant MAX_DEVIATION_LIMIT_BPS = 5_000; //batas max BPS 50% dari kurs

    uint256 public maxDeviationBps;
    int256 public minAllowedPrice;
    int256 public maxAllowedPrice;

    int80 private _latestRoundId; // jumlah api oracle di fetch
    int256 private _latestAnswer;
    uint256 private _latestUpdatedAt;

    error ZeroAddress();
    error InvalidPriceBounds();
    error InvalidDeviationBps();
    error PriceOutOfBounds(int256 price);

    event PriceUpdated(
        uint80 indexed roundId,
        int256 price,
        uint256 timestamp,
        address indexed updater
    );
    event BoundsUpdate(
        int256 minPrice,
        int256 maxPrice,
        uint256 maxDeviationBps
    );

    constructor(
        address admin,
        address relayer,
        int256 initialPrice,
        int256 minPrice,
        int256 maxPrice,
        uint256 maxDeviationBps_
    ) {
        if (admin == address(0) || relayer == address(0)) revert ZeroAddress();
        if (minPrice <= 0 || minPrice >= maxPrice) revert InvalidPriceBounds();
        if (
            maxDeviationBps_ == 0 || maxDeviationBps_ > MAX_DEVIATION_LIMIT_BPS
        ) {
            revert InvalidDeviationBps();
        }
        if (initialPrice < minPrice || initialPrice > maxPrice) {
            revert PriceOutOfBounds(initialPrice);
        }

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ORACLE_UPDATER_ROLE, relayer);

        minAllowedPrice = minPrice;
        maxAllowedPrice = maxPrice;
        maxDeviationBps = maxDeviationBps_;

        _latestRoundId = 1;
        _latestAnswer = initialPrice;
        _latestUpdatedAt = block.timestamp;

        emit BoundsUpdate(minPrice, maxPrice, maxDeviationBps_);
        emit PriceUpdated(1, initialPrice, block.timestamp, admin);
    }
}
