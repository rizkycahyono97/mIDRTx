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
    error ZeroAmount();
    error SlippageExceeded(uint256 actualOut, uint256 minOut);
    error InsufficientPoolLiquidity(uint256 available, uint256 required);

    event ParametersUpdated(uint256 newFeeBps, uint256 newMaxPriceAge);
    event OracleUpdated(address oldOracle, address indexed newOracle);
    event LiquidityRemoved(
        address indexed recipient,
        uint256 usdtAmount,
        uint256 idrtAmount
    );
    event LiquidityAdded(
        address indexed provider,
        uint256 usdtAmount,
        uint256 idrtAmount
    );
    event Swapped(
        address indexed user,
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountId,
        uint256 amountOut,
        uint256 feeAmount,
        uint256 oraclePrice
    );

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

    /**
     * @dev menghitung estimasi dari idrt ke usdt setelah di potong Fee
     */
    function quoteIdrtToUsdt(
        uint256 idrtAmountIn
    )
        public
        view
        returns (uint256 netUsdtOut, uint256 feeAmount, uint256 oraclePrice)
    {
        oraclePrice = _getValidatedPrice(); // price dari oracle

        // menghitung konversinya, dan hasilnya dijadikan  desimal
        uint256 grossUsdtOut = Math.mulDiv(
            idrtAmountIn,
            oraclePrice,
            DECIMAL_SCALE
        );

        // menhitung  fee
        feeAmount = Math.mulDiv(grossUsdtOut, feeBps, BPS_DENOMINATOR);
        netUsdtOut = grossUsdtOut - feeAmount;
    }

    /**
     * @param minIdrtOut batas harga yg diterima pengguna
     * @dev function untuk swap dari USDT ke IDRT
     */
    function swapUsdtToIdrt(
        uint256 usdtAmountIn,
        uint256 minIdrtOut
    ) external nonReentrant whenNotPaused returns (uint256 netIdrtOut) {
        if (usdtAmountIn == 0) revert ZeroAmount();

        uint256 feeAmount;
        uint256 oraclePrice;
        (netIdrtOut, feeAmount, oraclePrice) = quoteUsdtToIdrt(usdtAmountIn);

        if (netIdrtOut < minIdrtOut) {
            revert SlippageExceeded(netIdrtOut, minIdrtOut);
        }

        uint256 poolIdrtBalance = idrt.balanceOf(address(this));
        if (poolIdrtBalance < netIdrtOut) {
            revert InsufficientPoolLiquidity(poolIdrtBalance, netIdrtOut);
        }

        //mengambil mUSDT dari user
        usdt.safeTransferFrom(msg.sender, address(this), usdtAmountIn);
        //mengirim mUSDT di contract ke user
        usdt.safeTransfer(msg.sender, netIdrtOut);

        emit Swapped(
            msg.sender,
            address(usdt),
            address(idrt),
            usdtAmountIn,
            netIdrtOut,
            feeAmount,
            oraclePrice
        );
    }

    /**
     * @param minUsdtOut batas harga yg diterima pengguna
     * @dev function untuk swap dari IDRT ke USDT
     */
    function swapIdrtToUsdt(
        uint256 idrtAmountIn,
        uint256 minUsdtOut
    ) external nonReentrant whenNotPaused returns (uint256 netUsdtOut) {
        if (idrtAmountIn == 0) revert ZeroAmount();

        uint256 feeAmount;
        uint256 oraclePrice;
        (netUsdtOut, feeAmount, oraclePrice) = quoteIdrtToUsdt(idrtAmountIn);

        if (netUsdtOut < minUsdtOut) {
            revert SlippageExceeded(netUsdtOut, minUsdtOut);
        }

        uint256 poolUsdtBalance = idrt.balanceOf(address(this));
        if (poolUsdtBalance < netUsdtOut) {
            revert InsufficientPoolLiquidity(poolUsdtBalance, netUsdtOut);
        }

        //mengambil mUSDT dari user
        usdt.safeTransferFrom(msg.sender, address(this), idrtAmountIn);
        //mengirim mUSDT di contract ke user
        usdt.safeTransfer(msg.sender, netUsdtOut);

        emit Swapped(
            msg.sender,
            address(usdt),
            address(idrt),
            idrtAmountIn,
            netUsdtOut,
            feeAmount,
            oraclePrice
        );
    }

    /**
     * @dev menambah luquiditas contract
     */
    function addLuquidity(
        uint256 usdtAmount,
        uint256 idrtAmount
    ) external onlyRole(TREASURY_ROLE) {
        if (usdtAmount == 0 && idrtAmount == 0) revert ZeroAmount();
        if (usdtAmount > 0) {
            usdt.safeTransferFrom(msg.sender, address(this), usdtAmount);
        }
        if (idrtAmount > 0) {
            idrt.safeTransferFrom(msg.sender, address(this), idrtAmount);
        }

        emit LiquidityAdded(msg.sender, usdtAmount, idrtAmount);
    }

    /**
     * @dev menarik liquiditas contract
     */
    function removeLiquidity(
        address to,
        uint256 usdtAmount,
        uint256 idrtAmount
    ) external onlyRole(TREASURY_ROLE) nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        if (usdtAmount == 0 && idrtAmount == 0) revert ZeroAmount();

        if (usdtAmount > 0) {
            uint256 availableUsdt = usdt.balanceOf(address(this));
            if (availableUsdt < usdtAmount) {
                revert InsufficientPoolLiquidity(availableUsdt, usdtAmount);
            }
            usdt.safeTransfer(to, usdtAmount);
        }

        if (idrtAmount > 0) {
            uint256 availableIdrt = idrt.balanceOf(address(this));
            if (availableIdrt < idrtAmount) {
                revert InsufficientPoolLiquidity(availableIdrt, idrtAmount);
            }
            usdt.safeTransfer(to, idrtAmount);
        }

        emit LiquidityRemoved(to, usdtAmount, idrtAmount);
    }

    function setParameters(
        uint256 newFeeBps,
        uint256 newMaxPriceAge
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newFeeBps > MAX_FEE_BPS) revert InvalidFeeBps();
        if (newMaxPriceAge == 0) revert InvalidMaxPriceAge();

        feeBps = newFeeBps;
        maxPriceAge = newMaxPriceAge;

        emit ParametersUpdated(newFeeBps, newMaxPriceAge);
    }

    function setOracle(
        address newOracle
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newOracle == address(0)) revert ZeroAddress();
        if (UsdIdrOracle(newOracle).decimals() != EXPECTED_ORACLE_DECIMALS) {
            revert InvalidDecimals();
        }

        address oldOracle = address(oracle);
        oracle = UsdIdrOracle(newOracle);

        emit OracleUpdated(oldOracle, newOracle);
    }

    function pause() external onlyRole(PAUSER_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(PAUSER_ROLE) {
        _unpause();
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
