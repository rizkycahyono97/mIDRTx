// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {MockIDRT} from "../src/MockIDRT.sol";

contract MockIDRTTest is Test {
    MockIDRT internal usdt;

    address internal admin = makeAddr("admin");
    address internal minter = makeAddr("minter");
    address internal user = makeAddr("user");
    address internal attacker = makeAddr("attacker");

    function setUp() public {
        usdt = new MockIDRT(admin);
    }

    function test_MetadataDecimalsAndInitialRoles() public view {
        assertEq(usdt.name(), "Mock Tether USD");
        assertEq(usdt.symbol(), "mUSDT");
        assertEq(usdt.decimals(), 2);
        assertEq(usdt.totalSupply(), 0);

        assertTrue(usdt.hasRole(usdt.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(usdt.hasRole(usdt.MINTER_ROLE(), admin));
        assertFalse(usdt.hasRole(usdt.MINTER_ROLE(), attacker));
    }

    function test_RevertWhen_DeployWithZeroAddress() public {
        vm.expectRevert(MockIDRT.ZeroAddress.selector);
        new MockIDRT(address(0));
    }

    function test_MintByAdminAndGrantedMinter() public {
        uint256 firstMint = 1_000 * 1e6; // 1.000 mUSDT
        uint256 secondMint = 500 * 1e6; // 500 mUSDT

        vm.prank(admin);
        usdt.mint(user, firstMint);

        assertEq(usdt.balanceOf(user), firstMint);
        assertEq(usdt.totalSupply(), firstMint);

        // admin memberikan minter_role ke alamat minter baru
        bytes32 minterRole = usdt.MINTER_ROLE();
        vm.prank(admin);
        usdt.grantRole(minterRole, minter);

        vm.prank(minter);
        usdt.mint(user, secondMint);

        assertEq(usdt.balanceOf(user), firstMint + secondMint);
        assertEq(usdt.totalSupply(), firstMint + secondMint);
    }

    function test_RevertWhen_NonMinterCallsMint() public {
        bytes32 minterRole = usdt.MINTER_ROLE();

        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                attacker,
                minterRole
            )
        );
        usdt.mint(attacker, 1_000 * 1e6);
    }

    function test_RevertWhen_MintToZeroAddressOrZeroAmount() public {
        vm.startPrank(admin);

        vm.expectRevert(MockIDRT.ZeroAddress.selector);
        usdt.mint(address(0), 1_000 * 1e6);

        vm.expectRevert(MockIDRT.ZeroAmount.selector);
        usdt.mint(user, 0);

        vm.stopPrank();
    }

    function test_BurnAndBurnFrom() public {
        uint256 initialAmount = 1_000 * 1e6;
        uint256 directBurn = 300 * 1e6;
        uint256 delegatedBurn = 200 * 1e6;

        vm.prank(admin);
        usdt.mint(user, initialAmount);

        //user membakar sebagian tokennya
        vm.prank(user);
        usdt.burn(directBurn);

        assertEq(usdt.balanceOf(user), initialAmount - directBurn);
        assertEq(usdt.totalSupply(), initialAmount - directBurn);

        // user memberi allowance ke minter untuk membakar token via burnFrom
        vm.prank(user);
        usdt.approve(minter, delegatedBurn);

        vm.prank(minter);
        usdt.burnFrom(user, delegatedBurn);

        assertEq(
            usdt.balanceOf(user),
            initialAmount - (directBurn + delegatedBurn)
        );
        assertEq(
            usdt.totalSupply(),
            initialAmount - (directBurn + delegatedBurn)
        );
        assertEq(usdt.allowance(user, minter), 0); //jadi 0 lagi karena sudah dibakar
    }

    function test_RevertWhen_BurnExceedsBalance() public {
        uint256 minted = 100 * 1e6;
        uint256 burnAttempt = 101 * 1e6;

        vm.prank(admin);
        usdt.mint(user, minted);

        vm.prank(user);
        vm.expectRevert(
            abi.encodeWithSelector(
                IERC20Errors.ERC20InsufficientBalance.selector,
                user,
                minted,
                burnAttempt
            )
        );
        usdt.burn(burnAttempt);
    }

    function testFuzz_MintAndBurn(
        address recipient,
        uint256 mintAmount,
        uint256 burnAmount
    ) public {
        vm.assume(recipient != address(0));
        mintAmount = bound(mintAmount, 1, 1_000_000_000 * 1e6);
        burnAmount = bound(burnAmount, 0, mintAmount);

        vm.prank(admin);
        usdt.mint(recipient, mintAmount);

        vm.prank(recipient);
        usdt.burn(burnAmount);

        assertEq(usdt.balanceOf(recipient), mintAmount - burnAmount);
        assertEq(usdt.totalSupply(), mintAmount - burnAmount);
    }
}
