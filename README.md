# Art Auction Smart Contract

A robust Clarity smart contract for decentralized art auctions on the Stacks blockchain. This contract enables artists and collectors to create, bid on, and manage art auctions with built-in security features and automatic payment handling.

## Features

### Core Functionality
- **Create Auctions**: Artists can list artwork with customizable reserve prices and durations
- **Competitive Bidding**: Users place bids with automatic 5% minimum increment enforcement
- **Automatic Refunds**: Outbid users receive instant refunds to their withdrawal balance
- **Secure Settlements**: End auctions and claim proceeds with built-in platform fee deduction
- **Flexible Management**: Sellers can cancel auctions (if no bids) or extend durations

### Security & Efficiency
- **Authorization Controls**: Only sellers can manage their auctions
- **State Validation**: Comprehensive checks prevent invalid operations
- **Gas Optimization**: Pending withdrawals system reduces transaction costs
- **Safe Transfers**: All STX transfers include error handling and validation
- **Platform Fee System**: Configurable fee structure (default 2.5%)

## Contract Architecture

### Data Structures

**Auctions Map**
```clarity
{
  seller: principal,
  title: string (max 100 chars),
  art-uri: string (max 256 chars),
  reserve-price: uint,
  current-bid: uint,
  highest-bidder: optional principal,
  start-block: uint,
  end-block: uint,
  ended: bool,
  claimed: bool
}
