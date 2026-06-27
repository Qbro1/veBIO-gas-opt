# veBIO Gas-Optimized Smart Contract

This repository contains a heavily optimized version of the `veBIO` (Voting Escrow BIO) smart contract. The contract is designed for locking base tokens to receive voting power within the BIO Protocol ecosystem. 

The primary objective of this refactor is to maximize EVM gas efficiency, reduce deployment overhead, and fix mathematical precision vulnerabilities while strictly maintaining the original business logic and security posture.

## Key Optimizations Implemented

 Storage Layout Packing (Structural Optimization)
* **Original:** The `Lock` struct used five 256-bit slots (`uint256` for `amount`, `start`, `end`, `id`, and a separate `uint8` and `bool`), incurring massive `SSTORE` overhead (~100,000 gas per new lock).
* **Optimized:** Downcasted temporal variables (`start`, `end`) and the position `id` to `uint64` (safeguarded for billions of years). This allowed packing the struct into exactly **2 storage slots** (`amount` in slot 0, and all other metadata in slot 1). 
* **Gas Saved:** ~60,000 gas per `stake()` invocation.

 Math Simplification & Precision Fixes
* **Original:** The `_balanceOfLockAt` function calculated linear decay using a `DENOM` constant (10,000), performing nested multiplication and division: `(value * DENOM) / duration` followed by `(elapsed * decayRate) / DENOM`. This introduced multiple rounding-down steps (precision loss) and burned extra gas.
* **Optimized:** Simplified the algebraic formula directly to `value - ((value * elapsed) / duration)`. The `DENOM` constant was completely eliminated as it was mathematically redundant for the direct proportion.

 Gas-Efficient Loops & Storage Caching
* **Original:** Functions iterating over user positions (`balanceOfAt`, `_indexOf`, `stakedAmountOf`, `getPositions`) evaluated `locks[account].length` on every single iteration, leading to repeated costly `SLOAD` operations.
* **Optimized:** Cached array length into a local stack variable (`uint256 length = locks[account].length`) prior to the loop execution. Loop index increments (`i++`) were wrapped in `unchecked` blocks since index overflow is contextually impossible.

 Custom Errors over Require Strings
* **Original:** Used verbose error strings in `require` statements (e.g., `"Num weeks must be less than max weeks"`), which inflates contract bytecode size and deployment costs.
* **Optimized:** Implemented Solidity `error` selectors (e.g., `error InvalidNumWeeks()`). This saves significant gas during deployment and minimizes execution costs during a transaction revert.

 Removal of Redundant Reentrancy Guards
* **Original:** Functions like `extend()` and `toggleAutoRenew()` were guarded with the `nonReentrant` modifier.
* **Optimized:** Since these functions only mutate internal storage state and do not invoke any external contract interactions or token transfers, reentrancy is technically impossible. Removing the modifier eliminates unnecessary state reads/writes.

## Theoretical Gas Comparison

| Function / Action | Original (Gas) | Optimized (Gas) | Absolute Reduction |
| :--- | :--- | :--- | :--- |
| **Contract Deployment** | ~2,500,000 | ~2,100,000 | **~400,000 gas** |
| **`stake()`** | ~135,000 | ~75,000 | **~60,000 gas** |
| **`extend()`** | ~45,000 | ~40,000 | **~5,000 gas** |
| **`toggleAutoRenew()`** | ~45,000 | ~40,000 | **~5,000 gas** |
| **`balanceOf()`** (per lock) | ~3,500 | ~2,400 | **~1,100 gas** |

## Architecture & Dependencies
* **Solidity Version:** `0.8.20`
* **Framework Compatibility:** Foundry (Forge/Cast) or Hardhat.
* **Inheritance:** Uses OpenZeppelin Upgradeable contracts (`Initializable`, `AccessControlUpgradeable`, `VotesUpgradeable`, `ReentrancyGuardUpgradeable`).
