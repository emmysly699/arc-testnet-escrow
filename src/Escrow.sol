// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract Escrow {
    address public immutable BUYER;
    address public immutable SELLER;
    address public immutable PROTOCOL_TREASURY;
    address public immutable MULTISIG_ADMIN;

    uint256 public immutable TOTAL_AMOUNT;
    uint256 public immutable DEADLINE;
    uint256 public immutable MILESTONE_COUNT;

    uint256 public currentMilestone;
    uint256 public totalReleased;

    bool public isCancelled;
    bool public paused;

    uint256 private locked = 1;

    uint256 public constant PROTOCOL_FEE = 5;
    uint256 public constant SELLER_CLAIM_DELAY = 3 days;

    uint256[3] public milestonePercentages;

    bool public aiVerdictApproved;
    address public chainlinkOracle;

    event FundsDeposited(address indexed buyer, uint256 amount);
    event MilestoneReleased(uint256 indexed milestone, uint256 grossAmount, uint256 fee);
    event EscrowCancelled(uint256 refundAmount);
    event DeadlineRefund(address indexed buyer, uint256 amount);
    event SellerClaimed(uint256 amount);
    event Paused(bool status);
    event FeeTransferFailed(uint256 amount);
    event AiVerdictReceived(bool approved);

    modifier nonReentrant() {
        _nonReentrantBefore();
        _;
        _nonReentrantAfter();
    }

    function _nonReentrantBefore() internal {
        require(locked == 1, "Reentrant call");
        locked = 2;
    }

    function _nonReentrantAfter() internal {
        locked = 1;
    }

    modifier onlyBuyer() { _onlyBuyer(); _; }
    function _onlyBuyer() internal view {
        require(msg.sender == BUYER, "Only buyer");
    }

    modifier onlySeller() { _onlySeller(); _; }
    function _onlySeller() internal view {
        require(msg.sender == SELLER, "Only seller");
    }

    modifier onlyMultisig() { _onlyMultisig(); _; }
    function _onlyMultisig() internal view {
        require(msg.sender == MULTISIG_ADMIN, "Only multisig admin");
    }

    modifier onlyOracle() { _onlyOracle(); _; }
    function _onlyOracle() internal view {
        require(msg.sender == chainlinkOracle, "Only oracle");
    }

    modifier notCancelled() { _notCancelled(); _; }
    function _notCancelled() internal view {
        require(!isCancelled, "Cancelled");
    }

    modifier whenNotPaused() { _whenNotPaused(); _; }
    function _whenNotPaused() internal view {
        require(!paused, "Paused");
    }

    constructor(
        address _seller,
        address _treasury,
        address _multisigAdmin,
        address _chainlinkOracle,
        uint256 _durationInDays,
        uint256 _milestoneCount
    ) payable {
        require(msg.value > 0, "No funds");
        require(_seller != address(0), "Invalid seller");
        require(_treasury != address(0), "Invalid treasury");
        require(_multisigAdmin != address(0), "Invalid admin");
        require(_chainlinkOracle != address(0), "Invalid oracle");
        require(_seller != msg.sender, "Same address");
        require(_durationInDays > 0 && _durationInDays <= 365, "Invalid duration");
        require(_milestoneCount == 2 || _milestoneCount == 3, "Invalid milestones");

        BUYER = msg.sender;
        SELLER = _seller;
        PROTOCOL_TREASURY = _treasury;
        MULTISIG_ADMIN = _multisigAdmin;
        chainlinkOracle = _chainlinkOracle;
        TOTAL_AMOUNT = msg.value;
        DEADLINE = block.timestamp + (_durationInDays * 1 days);
        MILESTONE_COUNT = _milestoneCount;

        if (_milestoneCount == 2) {
            milestonePercentages[0] = 50;
            milestonePercentages[1] = 50;
        } else {
            milestonePercentages[0] = 30;
            milestonePercentages[1] = 40;
            milestonePercentages[2] = 30;
        }

        emit FundsDeposited(BUYER, TOTAL_AMOUNT);
    }

    function receiveAiVerdict(bool _approved)
        external onlyOracle notCancelled whenNotPaused
    {
        aiVerdictApproved = _approved;
        emit AiVerdictReceived(_approved);
    }

    function releaseMilestone()
        external onlyBuyer notCancelled whenNotPaused nonReentrant
    {
        require(currentMilestone < MILESTONE_COUNT, "All done");
        require(block.timestamp <= DEADLINE, "Expired");
        require(aiVerdictApproved, "AI verdict not approved");

        uint256 grossAmount;
        if (currentMilestone == MILESTONE_COUNT - 1) {
            grossAmount = address(this).balance;
        } else {
            uint256 percentage = milestonePercentages[currentMilestone];
            grossAmount = (TOTAL_AMOUNT * percentage) / 100;
        }

        require(totalReleased + grossAmount <= TOTAL_AMOUNT, "Over release");

        uint256 fee = (grossAmount * PROTOCOL_FEE) / 1000;
        uint256 netAmount = grossAmount - fee;

        currentMilestone++;
        totalReleased += grossAmount;
        aiVerdictApproved = false;

        (bool sent, ) = payable(SELLER).call{value: netAmount}("");
        require(sent, "Seller transfer failed");

        (bool feeSent, ) = payable(PROTOCOL_TREASURY).call{value: fee}("");
        if (!feeSent) { emit FeeTransferFailed(fee); }

        emit MilestoneReleased(currentMilestone, grossAmount, fee);
    }

    function cancelEscrow()
        external onlyBuyer notCancelled nonReentrant
    {
        require(currentMilestone == 0, "Already started");
        isCancelled = true;
        uint256 refund = address(this).balance;
        (bool sent, ) = payable(BUYER).call{value: refund}("");
        require(sent, "Refund failed");
        emit EscrowCancelled(refund);
    }

    function claimExpired()
        external onlyBuyer notCancelled nonReentrant
    {
        require(block.timestamp > DEADLINE, "Not expired");
        isCancelled = true;
        uint256 refund = address(this).balance;
        (bool sent, ) = payable(BUYER).call{value: refund}("");
        require(sent, "Refund failed");
        emit DeadlineRefund(BUYER, refund);
    }

    function sellerClaimAfterDeadline()
        external onlySeller notCancelled nonReentrant
    {
        require(block.timestamp > DEADLINE + SELLER_CLAIM_DELAY, "Wait 3 days");
        isCancelled = true;
        uint256 remaining = address(this).balance;
        (bool sent, ) = payable(SELLER).call{value: remaining}("");
        require(sent, "Transfer failed");
        emit SellerClaimed(remaining);
    }

    function togglePause() external onlyMultisig {
        paused = !paused;
        emit Paused(paused);
    }

    receive() external payable {
        revert("Direct payments not allowed");
    }

    function getBalance() external view returns (uint256) {
        return address(this).balance;
    }

    function isExpired() external view returns (bool) {
        return block.timestamp > DEADLINE;
    }

    function getMilestonePercentage(uint256 index) external view returns (uint256) {
        require(index < MILESTONE_COUNT, "Invalid index");
        return milestonePercentages[index];
    }
}