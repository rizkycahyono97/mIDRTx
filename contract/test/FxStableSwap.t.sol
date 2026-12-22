// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {MockUSDT} from "../src/MockUSDT.sol";
import {MockIDRT} from "../src/MockIDRT.sol";
import {UsdIdrOracle} from "../src/UsdIdrOracle.sol";
import {FxStableSwap} from "../src/FxStableSwap.sol";

contract WrongDecimalsToken is ERC20 {
    constructor() ERC20("Wrong Decimals", "WRG") {}
}

contract FxStableSwapTest is Test {
    MockUSDT internal usdt;
    MockIDRT internal idrt;
    UsdIdrOracle internal oracle;
    FxStableSwap internal swap;

    address internal admin = makeAddr("admin");
    address internal relayer = makeAddr("relayer");
    address internal treasury = makeAddr("treasury");
    address internal pauser = makeAddr("pauser");
    address internal alice = makeAddr("alice");
    address internal attacker = makeAddr("attacker");

    int256 internal constant INITIAL_PRICE = 16_000 * 1e8;
    int256 internal constant MIN_PRICE = 10_000 * 1e8;
    int256 internal constant MAX_PRICE = 30_000 * 1e8;
    uint256 internal constant MAX_DEVIATION_BPS = 500; // 5%

    uint256 internal constant FEE_BPS = 10; // 0.10 %
    uint256 internal constant MAX_PRICE_AGE = 1 hours;

    uint256 internal constant INITIAL_POOL_USDT = 100_000 * 1e6; //100,000 mUSDT
    uint256 internal constant INITIAL_POOL_IDRT = 2_000_000_000 * 1e2; // 2.000.000 mIDRT
}
