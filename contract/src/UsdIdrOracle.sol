// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

contract UsdIdrOracle is AccessControl {
    bytes32 public constant ORACLE_UPDATER_ROLE =
        keccak256("ORACLE_UPDATER_ROLE");
    uint8 public constant DECIMALS = 8;
    uint256 public constant MAX_DEVIATION_LIMIT_BPS = 5_000; //batas max BPS 50% dari kurs
    uint256 public constant BPS_DENOMINATOR = 10_000;

    uint256 public maxDeviationBps;
    int256 public minAllowedPrice;
    int256 public maxAllowedPrice;

    uint80 private _latestRoundId; // jumlah api oracle di fetch
    int256 private _latestAnswer;
    uint256 private _latestUpdatedAt;

    error ZeroAddress();
    error InvalidPriceBounds();
    error InvalidDeviationBps();
    error PriceOutOfBounds(int256 price);
    error DeviationTooHigh(
        int256 previousPrice,
        int256 newPrice,
        uint256 deviationBps
    );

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

    function decimals() external pure returns (uint8) {
        return DECIMALS;
    }

    /**
     * @param newPrice data yang dikirimkan api untuk merubah harga USDT dan IDRT
     * @dev function untuk merubah data USDT/IDRT di block dari API external
     */
    function updatePrice(
        int256 newPrice
    ) external onlyRole(ORACLE_UPDATER_ROLE) {
        if (newPrice < minAllowedPrice || newPrice > maxAllowedPrice) {
            revert PriceOutOfBounds(newPrice);
        }

        int256 prev = _latestAnswer;
        uint256 diff = newPrice > prev
            ? uint256(newPrice - prev)
            : uint256(prev - newPrice);
        uint256 deviationBps = (diff * BPS_DENOMINATOR) / uint256(prev); //presentase selisih

        if (deviationBps > maxDeviationBps) {
            revert DeviationTooHigh(prev, newPrice, deviationBps);
        }

        _latestRoundId += 1;
        _latestAnswer = newPrice;
        _latestUpdatedAt = block.timestamp;

        emit PriceUpdated(
            _latestRoundId,
            newPrice,
            block.timestamp,
            msg.sender
        );
    }

    /**
     * @dev pembaruan darurat oleh admin. jika terjadi gap pasar yang ekstrem
     */
    function emergencySetPrice(
        int256 newPrice
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newPrice < minAllowedPrice || newPrice > maxAllowedPrice) {
            revert PriceOutOfBounds(newPrice);
        }

        _latestRoundId += 1;
        _latestAnswer = newPrice;
        _latestUpdatedAt = block.timestamp;

        emit PriceUpdated(
            _latestRoundId,
            newPrice,
            block.timestamp,
            msg.sender
        );
    }

    /**
     * @dev function untuk memperbarui deviation
     */
    function setBounds(
        int256 newMinPrice,
        int256 newMaxPrice,
        uint256 newMaxDeviationBps
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newMinPrice <= 0 || newMinPrice >= newMaxPrice)
            revert InvalidPriceBounds();
        if (
            newMaxDeviationBps == 0 ||
            newMaxDeviationBps > MAX_DEVIATION_LIMIT_BPS
        ) {
            revert InvalidDeviationBps();
        }

        minAllowedPrice = newMinPrice;
        maxAllowedPrice = newMaxPrice;
        maxDeviationBps = newMaxDeviationBps;

        emit BoundsUpdate(newMinPrice, newMaxPrice, newMaxDeviationBps);
    }

    /**
     * @return roundId  // round terbaru
     * @return answer   // harga price terbaru
     * @return startedAt
     * @return updatedAt
     * @return anseweredInRound
     * @dev function untuk melihat data terbaru di contract
     */
    function latestRoundData()
        external
        view
        returns (
            uint80 roundId,
            int256 answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80 anseweredInRound
        )
    {
        return (
            _latestRoundId,
            _latestAnswer,
            _latestUpdatedAt,
            _latestUpdatedAt,
            _latestRoundId
        );
    }
}
