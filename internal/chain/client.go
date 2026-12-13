// Package chain talks to Avalanche Fuji contracts: it watches DexVault Deposit events
// and submits treasury-signed USDC withdrawal transactions.
package chain

import (
	"context"
	"strings"

	"github.com/ethereum/go-ethereum/accounts/abi"
	"github.com/ethereum/go-ethereum/common"
	"github.com/ethereum/go-ethereum/ethclient"
)

const dexVaultABIJSON = `[
	{"type":"event","name":"Deposit","inputs":[
		{"name":"user","type":"address","indexed":true},
		{"name":"token","type":"address","indexed":true},
		{"name":"amount","type":"uint256","indexed":false},
		{"name":"timestamp","type":"uint256","indexed":false}
	]},
	{"type":"function","name":"depositToken","stateMutability":"nonpayable","inputs":[
		{"name":"token","type":"address"},
		{"name":"amount","type":"uint256"}
	],"outputs":[]},
	{"type":"function","name":"withdrawToken","stateMutability":"nonpayable","inputs":[
		{"name":"token","type":"address"},
		{"name":"to","type":"address"},
		{"name":"amount","type":"uint256"}
	],"outputs":[]},
	{"type":"function","name":"recordWithdrawalApproval","stateMutability":"nonpayable","inputs":[
		{"name":"user","type":"address"},
		{"name":"amount","type":"uint256"}
	],"outputs":[]}
]`

// Some already-deployed Fuji vaults emit the original Deposit event without
// the token field. Keep its signature so the listener can index deposits from
// those deployments as well as the current token-indexed event above.
const legacyDepositABIJSON = `[
	{"type":"event","name":"Deposit","inputs":[
		{"name":"user","type":"address","indexed":true},
		{"name":"amount","type":"uint256","indexed":false},
		{"name":"timestamp","type":"uint256","indexed":false}
	]}
]`

const erc20ABIJSON = `[
	{"type":"function","name":"transfer","stateMutability":"nonpayable","inputs":[
		{"name":"to","type":"address"},
		{"name":"amount","type":"uint256"}
	],"outputs":[{"name":"","type":"bool"}]},
	{"type":"function","name":"balanceOf","stateMutability":"view","inputs":[
		{"name":"account","type":"address"}
	],"outputs":[{"name":"","type":"uint256"}]}
]`

type Client struct {
	ETH *ethclient.Client
	// TokenAddress is the on-chain token the treasury signer withdraws
	// (submitTx's own ERC20 transfer call in signer.go) — withdrawals stay
	// single-token (USDC) for now even as deposits become multi-token, so
	// this is kept distinct from the deposit-side token map below rather
	// than repurposed for both.
	VaultAddress       common.Address
	TokenAddress       common.Address
	VaultABI           abi.ABI
	TokenABI           abi.ABI
	DepositTopic       common.Hash
	LegacyDepositTopic common.Hash
	// DepositTokenLabels maps each on-chain token address DexVault has been
	// configured to accept (via its owner-only setSupportedToken call — see
	// dex-contracts/contracts/DexVault.sol) to the real on-chain asset
	// label the listener should record in InsertDeposit's audit trail
	// (e.g. "USDC", "USDT"). Every one of these assets is pegged 1:1 to the
	// platform's own internal stable BI2XUSD, which is always what actually
	// gets credited (see handleDeposit) regardless of which of these was
	// deposited — this map only decides the deposit's own label, not what
	// it credits.
	DepositTokenLabels map[common.Address]string
}

// NewClient's tokenLabels maps each additionally-supported deposit token's
// address to its label (e.g. {"0x...": "USDT"}) — USDC is always included
// automatically via usdcAddress, kept as its own required parameter since
// every existing deployment already configures it and it's also the
// withdrawal-side TokenAddress.
func NewClient(ctx context.Context, rpcURL, vaultAddress, usdcAddress string, tokenLabels map[string]string) (*Client, error) {
	eth, err := ethclient.DialContext(ctx, rpcURL)
	if err != nil {
		return nil, err
	}

	parsedVaultABI, err := abi.JSON(strings.NewReader(dexVaultABIJSON))
	if err != nil {
		return nil, err
	}
	parsedTokenABI, err := abi.JSON(strings.NewReader(erc20ABIJSON))
	if err != nil {
		return nil, err
	}
	legacyDepositABI, err := abi.JSON(strings.NewReader(legacyDepositABIJSON))
	if err != nil {
		return nil, err
	}

	depositLabels := map[common.Address]string{common.HexToAddress(usdcAddress): "USDC"}
	for addr, label := range tokenLabels {
		depositLabels[common.HexToAddress(addr)] = label
	}

	return &Client{
		ETH:                eth,
		VaultAddress:       common.HexToAddress(vaultAddress),
		TokenAddress:       common.HexToAddress(usdcAddress),
		VaultABI:           parsedVaultABI,
		TokenABI:           parsedTokenABI,
		DepositTopic:       parsedVaultABI.Events["Deposit"].ID,
		LegacyDepositTopic: legacyDepositABI.Events["Deposit"].ID,
		DepositTokenLabels: depositLabels,
	}, nil
}
