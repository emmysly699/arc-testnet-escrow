// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract Escrow {
    address public buyer;
    address public seller;
    uint256 public amount;
    bool public isComplete;
    bool public isCancelled;

    event FundsDeposited(address buyer, uint256 amount);
    event FundsReleased(address seller, uint256 amount);
    event FundsCancelled(address buyer, uint256 amount);

    constructor(address _seller) payable {
        buyer = msg.sender;
        seller = _seller;
        amount = msg.value;
        emit FundsDeposited(buyer, amount);
    }

    function confirmDelivery() external {
        require(msg.sender == buyer, "Only buyer can confirm");
        require(!isComplete, "Already completed");
        require(!isCancelled, "Already cancelled");
        isComplete = true;
        (bool sent, ) = payable(seller).call{value: amount}("");
        require(sent, "Transfer to seller failed");
        emit FundsReleased(seller, amount);
    }

    function cancelEscrow() external {
        require(msg.sender == buyer, "Only buyer can cancel");
        require(!isComplete, "Already completed");
        require(!isCancelled, "Already cancelled");
        isCancelled = true;
        (bool sent, ) = payable(buyer).call{value: amount}("");
        require(sent, "Transfer to buyer failed");
        emit FundsCancelled(buyer, amount);
    }
}
