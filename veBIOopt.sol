// SPDX-License-Identifier: MIT
pragma solidity 0.8.20; 

import {IERC20} from "oz/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "oz/contracts/token/ERC20/utils/SafeERC20.sol";
import {VotesUpgradeable} from "ozUpgradeable/contracts/governance/utils/VotesUpgradeable.sol";
import {AccessControlUpgradeable} from "ozUpgradeable/contracts/access/AccessControlUpgradeable.sol";
import {ReentrancyGuardUpgradeable, Initializable} from "ozUpgradeable/contracts/utils/ReentrancyGuardUpgradeable.sol";

contract veBIO is Initializable, ReentrancyGuardUpgradeable, AccessControlUpgradeable, VotesUpgradeable {
    using SafeERC20 for IERC20;

  
    struct Lock {
        uint256 amount;   
        uint64 start;     
        uint64 end;       
        uint64 id;        
        uint8 numWeeks;    
        bool autoRenew;   
    }

    
    error AmountZero();
    error InvalidNumWeeks();
    error InvalidToken();
    error LockNotFound();
    error LockNotExpired();
    error LockIsAutoRenewing();
    error LockIsExpired();

    uint256 public constant MAX_POSITIONS = 200;
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");

   
    address public baseToken; 
    uint64 private _nextId;   
    uint8 public maxWeeks;    
    bool public adminUnlocked;

    mapping(address => Lock[]) public locks;

    event Stake(address indexed user, uint256 id, uint256 amount, uint8 numWeeks);
    event Withdraw(address indexed user, uint256 id, uint256 amount);
    event Extend(address indexed user, uint256 id, uint8 numWeeks);
    event AutoRenew(address indexed user, uint256 id, bool autoRenew);
    event AdminUnlocked(bool adminUnlocked);

    function initialize(address baseToken_, uint8 maxWeeks_) external initializer {
        __ReentrancyGuard_init();
        __AccessControl_init();
        __Votes_init();
        __EIP712_init("veBIO", "1");

        if (baseToken_ == address(0)) revert InvalidToken();
        
        baseToken = baseToken_;
        maxWeeks = maxWeeks_;
        _nextId = 1;

        _grantRole(DEFAULT_ADMIN_ROLE, _msgSender());
        _grantRole(ADMIN_ROLE, _msgSender());
    }

    function numPositions(address account) public view returns (uint256) {
        return locks[account].length;
    }

    function getPositions(address account, uint256 start, uint256 count) public view returns (Lock[] memory) {
        Lock[] memory results = new Lock[](count);
        uint256 length = locks[account].length; 
        uint256 j = 0;
        
        for (uint256 i = start; i < (start + count) && i < length; ) {
            results[j] = locks[account][i];
            unchecked { 
                ++i; 
                ++j; 
            }
        }
        return results;
    }

    function balanceOfAt(address account, uint256 timestamp) public view returns (uint256) {
        uint256 balance = 0;
        uint256 length = locks[account].length;
        
        for (uint256 i = 0; i < length; ) {
            balance += _balanceOfLockAt(locks[account][i], timestamp);
            unchecked { ++i; } 
        }
        return balance;
    }

    function balanceOf(address account) public view returns (uint256) {
        return balanceOfAt(account, block.timestamp);
    }

    function balanceOfLock(address account, uint256 index) public view returns (uint256) {
        return _balanceOfLockAt(locks[account][index], block.timestamp);
    }

    function _balanceOfLockAt(Lock memory lock, uint256 timestamp) internal view returns (uint256) {
        uint256 value = _calcValue(lock.amount, lock.autoRenew ? maxWeeks : lock.numWeeks);

        if (lock.autoRenew) return value;
        if (timestamp < lock.start || timestamp >= lock.end) return 0;

        uint256 duration = lock.end - lock.start;
        uint256 elapsed = timestamp - lock.start;

       
        return value - ((value * elapsed) / duration);
    }

    function stake(uint256 amount, uint8 numWeeks, bool autoRenew) external nonReentrant {
        if (amount == 0) revert AmountZero();
        if (numWeeks == 0 || numWeeks > maxWeeks) revert InvalidNumWeeks();

        IERC20(baseToken).safeTransferFrom(_msgSender(), address(this), amount);

        if (autoRenew) {
            numWeeks = maxWeeks;
        }

        uint64 startT = uint64(block.timestamp);
        uint64 endT = startT + uint64(numWeeks) * 1 weeks;

        Lock memory lock = Lock({
            amount: amount,
            start: startT,
            end: endT,
            numWeeks: numWeeks,
            autoRenew: autoRenew,
            id: _nextId
        });
        
        unchecked { ++_nextId; } 
        
        locks[_msgSender()].push(lock);
        emit Stake(_msgSender(), lock.id, amount, numWeeks);
        _transferVotingUnits(address(0), _msgSender(), amount);
    }

    function _calcValue(uint256 amount, uint8 numWeeks) internal view returns (uint256) {
        
        if (numWeeks >= maxWeeks) return amount;
        return (amount * numWeeks) / maxWeeks;
    }

    function _indexOf(address account, uint256 id) internal view returns (uint256) {
        uint256 length = locks[account].length;
        for (uint256 i = 0; i < length; ) {
            if (locks[account][i].id == id) {
                return i;
            }
            unchecked { ++i; }
        }
        revert LockNotFound();
    }

    function withdraw(uint256 id) external nonReentrant {
        address account = _msgSender();
        uint256 index = _indexOf(account, id);
        Lock memory lock = locks[account][index];

        if (block.timestamp < lock.end && !adminUnlocked) revert LockNotExpired();
        if (lock.autoRenew) revert LockIsAutoRenewing();

        uint256 amount = lock.amount;
        uint256 lastIndex = locks[account].length - 1;

        if (index != lastIndex) {
            locks[account][index] = locks[account][lastIndex];
        }
        locks[account].pop();

        IERC20(baseToken).safeTransfer(account, amount);
        emit Withdraw(account, id, amount);
        _transferVotingUnits(account, address(0), amount);
    }

   
    function toggleAutoRenew(uint256 id) external {
        address account = _msgSender();
        uint256 index = _indexOf(account, id);

        Lock storage lock = locks[account][index];
        lock.autoRenew = !lock.autoRenew;
        lock.numWeeks = maxWeeks;
        lock.start = uint64(block.timestamp);
        lock.end = uint64(block.timestamp) + uint64(lock.numWeeks) * 1 weeks;

        emit AutoRenew(account, id, lock.autoRenew);
    }

  
    function extend(uint256 id, uint8 numWeeks) external {
        address account = _msgSender();
        uint256 index = _indexOf(account, id);
        Lock storage lock = locks[account][index];
        
        if (lock.autoRenew) revert LockIsAutoRenewing();
        if (block.timestamp >= lock.end) revert LockIsExpired();
        if ((lock.numWeeks + numWeeks) > maxWeeks) revert InvalidNumWeeks();
        
        lock.numWeeks += numWeeks;
        lock.end += uint64(numWeeks) * 1 weeks;

        emit Extend(account, id, numWeeks);
    }

    function setMaxWeeks(uint8 maxWeeks_) external onlyRole(ADMIN_ROLE) {
        maxWeeks = maxWeeks_;
    }

    function getMaturity(address account, uint256 id) public view returns (uint256) {
        uint256 index = _indexOf(account, id);
        Lock memory lock = locks[account][index];
        
        if (!lock.autoRenew) return lock.end;
        return block.timestamp + uint256(maxWeeks) * 1 weeks;
    }

    function name() public pure returns (string memory) {
        return "veBIO";
    }

    function symbol() public pure returns (string memory) {
        return "veBIO";
    }

    function decimals() public pure returns (uint8) {
        return 18;
    }

    function setAdminUnlocked(bool adminUnlocked_) external onlyRole(ADMIN_ROLE) {
        adminUnlocked = adminUnlocked_;
        emit AdminUnlocked(adminUnlocked);
    }

    function _getVotingUnits(address account) internal view virtual override returns (uint256) {
        return stakedAmountOf(account);
    }

    function stakedAmountOf(address account) public view returns (uint256) {
        uint256 amount = 0;
        uint256 length = locks[account].length;
        
        for (uint256 i = 0; i < length; ) {
            amount += locks[account][i].amount;
            unchecked { ++i; }
        }
        return amount;
    }
}