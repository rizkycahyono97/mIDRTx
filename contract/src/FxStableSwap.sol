// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {UsdIdrOracle} from "./UsdIdrOracle.sol";

contract FxStableSwap is AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant TREASURY_ROLE = keccak256("TREASURY_ROLE");
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");

    uint8 private constant EXPECTED_USDT_DECIMALS = 6;
    uint8 private constant EXPECTED_IDRT_DECIMALS = 2;
    uint8 private constant EXPECTED_ORACLE_DECIMALS = 8;

    uint256 public constant BPS_DENOMINATOR = 10_000;
    uint256 public constant MAX_FEE_BPS = 500; // max fee 5%
    // (10^6 USDT * 10^8 Oracle) / 10^2 IDRT = 10^12
    uint256 private constant DECIMAL_SCALE = 1e12;

    IERC20 public immutable usdt;
    IERC20 public immutable idrt;
    UsdIdrOracle public oracle;

    uint256 public feeBps;
    uint256 public maxPriceAge; //batas waktu sync harga dari oracle

    error ZeroAddress();
    error SameToken();
    error InvalidFeeBps();
    error InvalidMaxPriceAge();
    error InvalidDecimals();
    error InvalidOraclePrice();
    //error sync harga oracle yang terlalu lama
    error StaleOraclePrice(uint256 updatedAt, uint256 currentTimeStamp);

    event ParametersUpdated(uint256 newFeeBps, uint256 newMaxPriceAge);
    event OracleUpdated(address oldOracle, address indexed newOracle);

    constructor(
        address admin,
        address usdt_,
        address idrt_,
        address oracle_,
        uint256 feeBps_,
        uint256 maxPriceAge_
    ) {
        if (
            admin == address(0) ||
            usdt_ == address(0) ||
            idrt_ == address(0) ||
            oracle_ == address(0)
        ) {
            revert ZeroAddress();
        }
        if (usdt_ == idrt_) revert SameToken();
        if (feeBps_ > MAX_FEE_BPS) revert InvalidFeeBps();
        if (maxPriceAge_ == 0) revert InvalidMaxPriceAge();

        if (
            IERC20Metadata(usdt_).decimals() != EXPECTED_USDT_DECIMALS ||
            IERC20Metadata(idrt_).decimals() != EXPECTED_USDT_DECIMALS ||
            UsdIdrOracle(oracle_).decimals() != EXPECTED_ORACLE_DECIMALS
        ) {
            revert InvalidDecimals();
        }

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(TREASURY_ROLE, admin);
        _grantRole(PAUSER_ROLE, admin);

        usdt = IERC20(usdt_);
        idrt = IERC20(idrt_);
        oracle = UsdIdrOracle(oracle_);
        feeBps = feeBps_;
        maxPriceAge = maxPriceAge_;

        emit ParametersUpdated(feeBps_, maxPriceAge_);
        emit OracleUpdated(address(0), oracle_);
    }

    /**
     * @dev mengembalikan jumlah luquiditas dari token
     */
    function getReserves()
        external
        view
        returns (uint256 usdtReserve, uint256 idrtReserve)
    {
        return (usdt.balanceOf(address(this)), idrt.balanceOf(address(this)));
    }

    /**
     * @dev menghitung estimasi dari usdt ke idrt setelah di potong Fee
     */
    function quoteUsdtToIdrt(
        uint256 usdtAmountIn
    )
        public
        view
        returns (uint256 netIdrtOut, uint256 feeAmount, uint256 oraclePrice)
    {
        oraclePrice = _getValidatedPrice(); // price dari oracle

        // menghitung konversinya, dan hasilnya dijadikan  desimal
        uint256 grossIdrtOut = Math.mulDiv(
            usdtAmountIn,
            oraclePrice,
            DECIMAL_SCALE
        );

        // menhitung  fee
        feeAmount = Math.mulDiv(grossIdrtOut, feeBps, BPS_DENOMINATOR);
        netIdrtOut = grossIdrtOut - feeAmount;
    }

    function _getValidatedPrice() internal view returns (uint256) {
        (, int256 answer, , uint256 updatedAt, ) = oracle.latestRoundData();
        if (answer <= 0) revert InvalidOraclePrice();
        if (block.timestamp - updatedAt > maxPriceAge) {
            revert StaleOraclePrice(updatedAt, block.timestamp);
        }

        return uint256(answer);
    }
}
