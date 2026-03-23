#  OrangeFlow

> Automated Bitcoin DCA on Stacks — Stack sats on autopilot, powered by Clarity.

OrangeFlow is a non-custodial Dollar-Cost Averaging protocol built on the [Stacks blockchain](https://stacks.co). Users deposit STX, set a recurring purchase schedule, and the protocol automatically swaps into sBTC at every interval — giving anyone a simple, trust-minimized way to accumulate Bitcoin over time.

---

##  Features

- **Non-custodial** — your STX and sBTC never leave your control
- **Flexible schedules** — set any DCA interval from 1 Bitcoin day (~144 blocks) upward
- **Keeper-compatible** — any wallet or bot can trigger executions; no centralised cron needed
- **DEX-agnostic** — integrates with any DEX that implements the `dex-trait` (ALEX, Velar, etc.)
- **Pause / resume / cancel** — full lifecycle control over your plan
- **Protocol fee** — transparent 0.30% fee, adjustable by governance (capped at 5%)
- **Emergency pause** — owner can halt the protocol instantly if needed

---

##  Architecture

```
orangeflow/
├── contracts/
│   ├── traits/
│   │   └── dex-trait.clar        # Standard DEX interface
│   └── orange-flow.clar          # Core DCA protocol contract
├── tests/
│   └── orange-flow_test.ts       # Clarinet test suite
├── Clarinet.toml                 # Project config
└── README.md
```

### Core Contract — `orange-flow.clar`

| Function | Description |
|---|---|
| `deposit` | Deposit STX to fund future DCA executions |
| `withdraw-stx` | Reclaim unused STX from the contract |
| `withdraw-sbtc` | Withdraw accumulated sBTC to your wallet |
| `create-plan` | Create a new DCA plan with amount + interval |
| `update-plan` | Modify amount or interval on an existing plan |
| `pause-plan` | Temporarily stop a plan from executing |
| `resume-plan` | Re-activate a paused plan |
| `cancel-plan` | Permanently cancel a plan |
| `execute-dca` | Trigger a DCA swap for any user (callable by anyone) |

### Read-only helpers

| Function | Description |
|---|---|
| `get-plan` | Fetch full plan data for a user |
| `get-stx-balance` | STX balance held for a user |
| `get-sbtc-balance` | sBTC balance ready to withdraw |
| `is-executable` | Returns `true` if a user's plan is ready to run |
| `blocks-until-next-execution` | How many blocks until next eligible execution |
| `get-protocol-stats` | Global protocol metrics |

---

##  How it works

```
User                    OrangeFlow Contract              DEX (ALEX/Velar)
 │                              │                               │
 │── deposit(100 STX) ─────────►│                               │
 │── create-plan(10 STX, 144) ──►│                               │
 │                              │                               │
 │  (144 Bitcoin blocks pass)   │                               │
 │                              │                               │
 │  Keeper/Anyone               │                               │
 │── execute-dca(user, dex) ───►│── swap 10 STX → sBTC ────────►│
 │                              │◄── sBTC received ─────────────│
 │                              │                               │
 │── withdraw-sbtc() ──────────►│                               │
 │◄── sBTC sent to wallet ───────│                               │
```

---

##  Getting Started

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v1.7+
- [Node.js](https://nodejs.org) v18+ (for test runner)
- [Deno](https://deno.land) v1.30+

### Installation

```bash
# Clone the repo
git clone https://github.com/chika511/Orange-Flows.git
cd orangeflow

# Verify the project
clarinet check
```

### Run tests

```bash
clarinet test
```

### Launch the REPL

```bash
clarinet console
```

### Example — create a plan in the REPL

```clarity
;; Deposit 100 STX
(contract-call? .orange-flow deposit u100000000)

;; Create a plan: 10 STX every ~1 day (144 blocks)
(contract-call? .orange-flow create-plan u10000000 u144)

;; Check your plan
(contract-call? .orange-flow get-plan tx-sender)

;; Check if executable
(contract-call? .orange-flow is-executable tx-sender)
```

---

##  Roadmap

- [ ] sBTC SIP-010 withdrawal integration (live sBTC contract)
- [ ] Keeper incentive rewards (small bonus for executing DCA on behalf of users)
- [ ] Multi-asset DCA (swap STX → any SIP-010 token)
- [ ] Frontend dApp (Next.js + Stacks.js)
- [ ] Governance token and DAO for fee/parameter changes
- [ ] Analytics dashboard (execution history, avg price, DCA performance)
- [ ] Mobile-friendly PWA