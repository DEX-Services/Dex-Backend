// cmd/server/main.go runs the Dex-Backend wallet auth service.
package main

import (
	"context"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/dex/dex-backend/internal/api"
	"github.com/dex/dex-backend/internal/auth"
	"github.com/dex/dex-backend/internal/bi2xprice"
	"github.com/dex/dex-backend/internal/chain"
	"github.com/dex/dex-backend/internal/db"
	"github.com/dex/dex-backend/internal/engineclient"
	"github.com/dex/dex-backend/internal/feeconfig"
	"github.com/dex/dex-backend/internal/p2psse"
	"github.com/dex/dex-backend/internal/propfirmclient"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/dex/dex-backend/internal/sessions"
	"github.com/dex/dex-backend/internal/storage"
	"github.com/joho/godotenv"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo})))

	if err := godotenv.Load(); err != nil {
		slog.Info("no .env file, using env vars")
	}

	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()

	v2Release, err := loadStandardV2GatewayStartup(standardAllTenGatewayHoldRoot, 0, os.Getenv("FUTURES_V2_GATEWAY_RELEASE_FILE"))
	if err != nil {
		slog.Error("standard Futures V2 gateway release config rejected")
		os.Exit(1)
	}
	// No reviewed held matcher provider is registered yet. Reject a
	// requested wired config before opening any databases or services.
	var v2Provider api.StandardFuturesV2GatewayProvider
	if v2Release.Mode == "wired" && v2Provider == nil {
		slog.Error("standard Futures V2 gateway requires the approved held matcher provider")
		os.Exit(1)
	}

	pool, err := db.New(ctx, os.Getenv("POSTGRES_SERVICE_URI"))
	if err != nil {
		slog.Error("postgres initialization failed", "err", err)
		os.Exit(1)
	}
	defer pool.Close()

	jwtSecret := os.Getenv("JWT_SECRET")
	if jwtSecret == "" {
		slog.Error("JWT_SECRET not set")
		os.Exit(1)
	}

	userRepo := repo.NewUserRepo(pool)
	ledgerRepo := repo.NewLedgerRepo(pool)
	adminRepo := repo.NewAdminRepo(pool)
	p2pRepo := repo.NewP2PRepo(pool)
	if b2Store, err := storage.NewB2Store(ctx, os.Getenv("B2_ENDPOINT"), os.Getenv("B2_REGION"), os.Getenv("B2_BUCKET"), os.Getenv("B2_KEY_ID"), os.Getenv("B2_APPLICATION_KEY")); err != nil {
		slog.Warn("B2 object storage not configured, P2P proofs will be stored in Postgres", "err", err)
	} else {
		p2pRepo.WithProofStorage(b2Store)
	}
	allocationRepo := repo.NewBI2XAllocationRepo(pool)
	feesClient := feeconfig.New(pool)
	feeTierRepo := repo.NewFeeTierRepo(ledgerRepo, feesClient)
	referralRepo := repo.NewReferralRepo(pool, ledgerRepo)
	userRepo.SetReferrals(referralRepo)
	engineClient := engineclient.New()
	propFirmClient := propfirmclient.New()
	propFirmPurchaseRepo := repo.NewPropFirmPurchaseRepo(pool)
	partnerRepo := repo.NewPartnerRepo(pool)
	go func() {
		ticker := time.NewTicker(30 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				if err := p2pRepo.ExpirePendingOrders(ctx, 100); err != nil && ctx.Err() == nil {
					slog.Error("expire pending P2P orders failed", "err", err)
				}
			}
		}
	}()

	// Retry-then-refund for BitDX Prop Firm purchases whose synchronous
	// provisioning attempt failed after the wallet was already debited
	// (PROP_FIRM_PLAN.md §3). No-ops safely if propFirmClient is disabled
	// (Provision returns an error every call, so nothing ever gets marked
	// fulfilled — retries just keep failing until PropFirmRetryMaxAttempts,
	// then refund).
	go func() {
		ticker := time.NewTicker(1 * time.Minute)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				api.RetryPropFirmProvisioning(ctx, propFirmPurchaseRepo, ledgerRepo, propFirmClient, slog.Default())
			}
		}
	}()

	// Partner profit-sharing daily split (see internal/api/partner_profit_split.go).
	// Hourly, not a precise midnight trigger — the job itself is idempotent
	// per UTC day via PartnerRepo.AlreadySplit, so an hourly cadence just
	// means the split lands within an hour of the day rolling over, same
	// tradeoff as the other ticker-driven jobs above.
	go func() {
		ticker := time.NewTicker(1 * time.Hour)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				api.RunDailyPartnerProfitSplit(ctx, partnerRepo, slog.Default())
			}
		}
	}()

	sessionStore, err := sessions.New(os.Getenv("REDIS_SERVICE_URI"))
	if err != nil {
		slog.Warn("session revocation disabled: redis not configured", "err", err)
		sessionStore = nil
	}

	srv := &api.Server{
		Nonces:       auth.NewNonceStore(),
		JWT:          auth.NewJWTIssuer(jwtSecret, 7*24*time.Hour),
		Users:        userRepo,
		Log:          slog.Default(),
		SecureCookie: os.Getenv("COOKIE_SECURE") != "false",
		TrustedProxy: os.Getenv("TRUSTED_PROXY"),
		P2PEvents:    p2psse.NewHub(),
		Sessions:     sessionStore,
	}
	go srv.Nonces.Run(ctx)

	stakingRepo := repo.NewStakingRepo(pool, ledgerRepo)
	sipSwpRepo := repo.NewSipSwpRepo(pool)
	walletSrv := &api.WalletServer{
		Server:       srv,
		Ledger:       ledgerRepo,
		Admins:       parseAdminAddresses(os.Getenv("ADMIN_WALLET_ADDRESSES")),
		EngineSecret: os.Getenv("ENGINE_SHARED_SECRET"),
		EngineClient: engineClient,
		Fees:         feesClient,
		Referrals:    referralRepo,
		Prediction:   repo.NewPredictionWalletRepo(pool),
		Staking:      stakingRepo,
	}
	if walletSrv.EngineSecret == "" {
		slog.Warn("ENGINE_SHARED_SECRET not set, /internal/balance/* disabled")
	}
	propFirmSrv := &api.PropFirmServer{
		Server:    srv,
		Ledger:    ledgerRepo,
		Purchases: propFirmPurchaseRepo,
		PropFirm:  propFirmClient,
	}
	partnerSrv := &api.PartnerServer{Server: srv, Partner: partnerRepo}
	if !propFirmClient.Enabled() {
		slog.Warn("PROPFIRM_BACKEND_URL or PROPFIRM_INTERNAL_SECRET not set, /prop-firm/purchase disabled")
	}
	adminSrv := &api.AdminServer{
		Server:        srv,
		Admin:         adminRepo,
		Users:         userRepo,
		Ledger:        ledgerRepo,
		P2P:           p2pRepo,
		Allocation:    allocationRepo,
		EngineClient:  engineClient,
		AdminLoginID:  os.Getenv("ADMIN_LOGIN_ID"),
		AdminPassword: os.Getenv("ADMIN_PASSWORD"),
	}
	if adminSrv.AdminLoginID == "" || adminSrv.AdminPassword == "" {
		slog.Warn("ADMIN_LOGIN_ID/ADMIN_PASSWORD not set, /admin/login disabled (set ADMIN_PASSWORD to a bcrypt hash)")
	}
	p2pSrv := &api.P2PServer{Server: srv, P2P: p2pRepo, Engine: engineClient, Fees: feesClient}
	tradeSrv := &api.TradeServer{Server: srv, Engine: engineClient, Ledger: ledgerRepo}
	if err := api.ConfigureStandardFuturesV2Gateway(ctx, tradeSrv, v2Release, v2Provider); err != nil {
		slog.Error("standard Futures V2 gateway registration denied")
		os.Exit(1)
	}
	feeSrv := &api.FeeServer{Server: srv, Fees: feesClient, FeeTiers: feeTierRepo, BI2XPrice: bi2xprice.NewHTTPReader()}
	referralSrv := &api.ReferralServer{Server: srv, Referrals: referralRepo}
	stakingSrv := &api.StakingServer{Server: srv, Staking: stakingRepo}
	sipSwpSrv := &api.SipSwpServer{Server: srv, Trade: tradeSrv, Plans: sipSwpRepo}
	// Runs unconditionally (unlike the withdrawal watchdog below, which is
	// gated on DEXVAULT_ADDRESS/TREASURY_PRIVATE_KEY) — a SIP/SWP plan is a
	// pure Spot MARKET order against the engine, with no on-chain/vault
	// dependency at all.
	go sipSwpSrv.RunSipSwpWorker(ctx)

	if vaultAddress := os.Getenv("DEXVAULT_ADDRESS"); vaultAddress != "" {
		// Additional deposit tokens beyond USDC (which chain.NewClient
		// always includes via its own usdcAddress parameter) — each must
		// already be registered on-chain via DexVault's owner-only
		// setSupportedToken call, or depositToken() rejects it regardless
		// of anything configured here. USDT_ADDRESS is optional; unset
		// means deposits stay USDC-only, same as before this map existed.
		depositTokenLabels := map[string]string{}
		if usdtAddress := os.Getenv("USDT_ADDRESS"); usdtAddress != "" {
			depositTokenLabels[usdtAddress] = "USDT"
		}
		chainClient, err := chain.NewClient(ctx, os.Getenv("FUJI_RPC_URL"), vaultAddress, os.Getenv("USDC_ADDRESS"), depositTokenLabels)
		if err != nil {
			slog.Error("failed to connect to Fuji RPC", "err", err)
			os.Exit(1)
		}

		startBlock, err := strconv.ParseUint(os.Getenv("DEXVAULT_DEPLOY_BLOCK"), 10, 64)
		if err != nil {
			startBlock = 0
		}

		listener := &chain.Listener{
			Client:       chainClient,
			Pool:         pool,
			Users:        userRepo,
			Ledger:       ledgerRepo,
			Log:          slog.Default(),
			StartBlock:   startBlock,
			EngineClient: engineClient,
		}
		go listener.Run(ctx)

		if treasuryKey := os.Getenv("TREASURY_PRIVATE_KEY"); treasuryKey != "" {
			chainID, err := strconv.ParseInt(os.Getenv("FUJI_CHAIN_ID"), 10, 64)
			if err != nil {
				chainID = 43113
			}
			signer, err := chain.NewSigner(chainClient, treasuryKey, chainID)
			if err != nil {
				slog.Error("failed to init treasury signer", "err", err)
				os.Exit(1)
			}
			walletSrv.Signer = signer
			// H3: a withdrawal previously could get stuck in "processing"
			// forever (server crash/restart mid-flight, a hung chain RPC or
			// engine-sync call) with no automatic recovery — only a human
			// noticing and calling /admin/withdraw-recover by hand. This
			// watchdog finds and retries those automatically.
			go walletSrv.RunWithdrawalWatchdog(ctx, 2*time.Minute)
		} else {
			slog.Warn("TREASURY_PRIVATE_KEY not set, /admin/withdraw-approve disabled")
		}
	} else {
		slog.Warn("DEXVAULT_ADDRESS not set, chain listener and withdrawal approval disabled")
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/auth/nonce", srv.Nonce)
	mux.HandleFunc("/auth/login", srv.Login)
	mux.HandleFunc("/auth/logout", srv.Logout)
	mux.HandleFunc("/auth/me", srv.Me)
	mux.HandleFunc("/admin/login", adminSrv.Login)
	mux.HandleFunc("/admin/dashboard", adminSrv.Dashboard)
	ordinaryRead := api.StandardOrdinaryClearingAdminConfig{
		Enabled:    os.Getenv("FUTURES_V2_ORDINARY_CLEARING_ADMIN_READ_ENABLED") == "true",
		SymbolsCSV: os.Getenv("FUTURES_V2_ORDINARY_CLEARING_ADMIN_READ_SYMBOLS"),
		Origin:     os.Getenv("FUTURES_V2_ORDINARY_CLEARING_ADMIN_READ_ORIGIN"),
	}
	if ordinaryRead.Enabled && api.StandardOrdinaryClearingAdminOrigin(ordinaryRead.Origin) {
		reader, readErr := repo.NewStandardOrdinaryClearingReader(ctx,
			os.Getenv("FUTURES_V2_ORDINARY_CLEARING_ADMIN_READ_DSN"),
			ordinaryRead.SymbolsCSV, os.Getenv("FUTURES_V2_ORDINARY_CLEARING_ADMIN_RELEASE_REF"))
		if readErr != nil {
			slog.Warn("standard ordinary clearing admin read configuration unavailable")
		} else {
			ordinaryRead.Reader = reader
			defer reader.Close()
		}
	}
	if err := api.RegisterStandardOrdinaryClearingAdmin(mux, adminSrv, ordinaryRead); err != nil {
		slog.Warn("standard ordinary clearing admin read registration unavailable")
	}

	treasuryMaxRaw, maxOK := api.ParseStandardOrdinaryTreasuryLimit(os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_MAX_AMOUNT"))
	treasuryAdmin := api.StandardOrdinaryTreasuryAdminConfig{
		Enabled:                       os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_ENABLED") == "true",
		SymbolsCSV:                    os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_SYMBOLS"),
		Origin:                        os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_ORIGIN"),
		TLSProxyIP:                    os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_TLS_PROXY_IP"),
		TLSProxyHeaderRewriteVerified: os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_TLS_PROXY_REWRITE_VERIFIED") == "true",
		OperatorMaxRaw:                treasuryMaxRaw,
	}
	if treasuryAdmin.Enabled && maxOK && api.StandardOrdinaryClearingAdminOrigin(treasuryAdmin.Origin) {
		epoch, epochErr := strconv.ParseInt(os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_RELEASE_EPOCH"), 10, 64)
		if epochErr == nil && epoch > 0 {
			a, err := repo.NewStandardOrdinaryTreasuryAuthority(ctx,
				os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_DSN"), repo.StandardV2WriteScope{
					ReleaseRef: os.Getenv("FUTURES_V2_ORDINARY_TREASURY_ADMIN_RELEASE_REF"),
					Epoch:      epoch, SymbolsCSV: treasuryAdmin.SymbolsCSV,
				})
			if err == nil {
				treasuryAdmin.Authority = a
				defer a.Close()
			}
		}
		if treasuryAdmin.Authority == nil {
			slog.Warn("standard ordinary Treasury admin authority unavailable")
		}
	}
	if err := api.RegisterStandardOrdinaryTreasuryAdmin(mux, adminSrv, treasuryAdmin); err != nil {
		slog.Warn("standard ordinary Treasury admin registration unavailable")
	}

	mux.HandleFunc("/admin/profile", adminSrv.Profile)
	mux.HandleFunc("/admin/p2p/appeals", adminSrv.P2PAppeals)
	mux.HandleFunc("/admin/p2p/prices", adminSrv.P2PPrices)
	mux.HandleFunc("/admin/p2p/proofs/download", adminSrv.P2PProofDownload)
	mux.HandleFunc("/admin/users/search", adminSrv.SearchUsers)
	mux.HandleFunc("/admin/users/balance", adminSrv.AdjustUserBalance)
	mux.HandleFunc("/admin/users/balance-detail", adminSrv.UserBalanceDetail)
	mux.HandleFunc("/admin/users/release-locks", adminSrv.ReleaseStuckLocks)
	mux.HandleFunc("/admin/halted", adminSrv.HaltedSymbols)
	mux.HandleFunc("/admin/resume", adminSrv.ResumeSymbol)
	mux.HandleFunc("/admin/bi2x-allocation", adminSrv.BI2XAllocationTotals)
	mux.HandleFunc("/admin/bi2x-allocation/history", adminSrv.BI2XAllocationHistory)
	mux.HandleFunc("/admin/swap-pool", adminSrv.SwapPoolStatus)
	mux.HandleFunc("/admin/swap-pool/topup", adminSrv.AdminTopUpSwapPool)
	mux.HandleFunc("/partner/login", partnerSrv.Login)
	mux.HandleFunc("/partner/profit", partnerSrv.Profit)
	mux.HandleFunc("/wallet/balance", walletSrv.Balance)
	mux.HandleFunc("/wallet/transactions", walletSrv.TransactionHistory)
	mux.HandleFunc("/wallet/balances-by-area", walletSrv.BalancesByArea)
	mux.HandleFunc("/wallet/withdraw-request", walletSrv.WithdrawRequest)
	mux.HandleFunc("/wallet/swap", walletSrv.Swap)
	mux.HandleFunc("/wallet/swap/max", walletSrv.SwapPoolMax)
	mux.HandleFunc("/wallet/transfer", walletSrv.Transfer)
	mux.HandleFunc("/wallet/prediction", walletSrv.PredictionWalletBalance)
	mux.HandleFunc("/wallet/prediction/fund", walletSrv.FundPredictionWallet)
	mux.HandleFunc("/wallet/prediction/unfund", walletSrv.UnfundPredictionWallet)
	mux.HandleFunc("/prop-firm/purchase", propFirmSrv.Purchase)
	mux.HandleFunc("/admin/withdraw-approve", walletSrv.AdminApproveWithdrawal)
	mux.HandleFunc("/admin/withdraw-recover", walletSrv.AdminRecoverWithdrawal)
	mux.HandleFunc("/internal/user/ensure", walletSrv.InternalEnsureUser)
	mux.HandleFunc("/internal/balance/lock", walletSrv.InternalLockBalance)
	mux.HandleFunc("/internal/balance/amend-reservation", walletSrv.InternalAmendSpotReservation)
	mux.HandleFunc("/internal/balance/spot-fok-lock", walletSrv.InternalLockSpotFOK)
	mux.HandleFunc("/internal/balance/unlock", walletSrv.InternalUnlockBalance)
	mux.HandleFunc("/internal/balance/replace-locks", walletSrv.InternalReplaceLocks)
	mux.HandleFunc("/internal/balance/release-locks", walletSrv.InternalReleaseLocks)
	mux.HandleFunc("/internal/balance/available", walletSrv.InternalAvailableBalance)
	mux.HandleFunc("/internal/balance/reset", walletSrv.InternalResetBalance)
	mux.HandleFunc("/internal/balance/sync", walletSrv.InternalSyncBalance)
	mux.HandleFunc("/internal/balance/settle", walletSrv.InternalSettleBalance)
	mux.HandleFunc("/internal/balance/spot-settle", walletSrv.InternalSettleSpot)
	mux.HandleFunc("/internal/settlement/fill", walletSrv.InternalSettleFill)
	mux.HandleFunc("/internal/balance/credit", walletSrv.InternalCreditBalance)
	mux.HandleFunc("/internal/treasury/credit", walletSrv.InternalCreditTreasury)
	mux.HandleFunc("/internal/balance/fee", walletSrv.InternalSettleFee)
	mux.HandleFunc("/internal/prediction-wallet/lock", walletSrv.InternalPredictionLock)
	mux.HandleFunc("/internal/prediction-wallet/unlock", walletSrv.InternalPredictionUnlock)
	mux.HandleFunc("/internal/prediction-wallet/debit", walletSrv.InternalPredictionDebit)
	mux.HandleFunc("/internal/prediction-wallet/credit", walletSrv.InternalPredictionCredit)
	mux.HandleFunc("/internal/prediction-wallet/available", walletSrv.InternalPredictionAvailable)
	mux.HandleFunc("/admin/engine-backfill", walletSrv.AdminEngineBackfill)
	mux.HandleFunc("/internal/engine-backfill", walletSrv.InternalEngineBackfill)
	mux.HandleFunc("/internal/balance/locked", walletSrv.InternalLockedBalances)
	mux.HandleFunc("/p2p/price", p2pSrv.Price)
	mux.HandleFunc("/p2p/catalog", p2pSrv.Catalog)
	mux.HandleFunc("/p2p/wallet", p2pSrv.Wallet)
	mux.HandleFunc("/p2p/profile", p2pSrv.Profile)
	mux.HandleFunc("/p2p/fee-rates", p2pSrv.FeeRates)
	mux.HandleFunc("/p2p/wallet/fund", p2pSrv.FundWallet)
	mux.HandleFunc("/p2p/wallet/unfund", p2pSrv.UnfundWallet)
	mux.HandleFunc("/p2p/listings", p2pSrv.Listings)
	mux.HandleFunc("/p2p/my-listings", p2pSrv.MyListings)
	mux.HandleFunc("/p2p/buy", p2pSrv.Buy)
	mux.HandleFunc("/p2p/orders/create", p2pSrv.Buy)
	mux.HandleFunc("/p2p/orders", p2pSrv.Orders)
	mux.HandleFunc("/p2p/order", p2pSrv.OrderDetail)
	mux.HandleFunc("/p2p/order/stream", p2pSrv.OrderStream)
	mux.HandleFunc("/p2p/payment-accounts", p2pSrv.PaymentAccounts)
	mux.HandleFunc("/p2p/order/messages", p2pSrv.OrderMessages)
	mux.HandleFunc("/p2p/order/proofs", p2pSrv.OrderProofs)
	mux.HandleFunc("/p2p/order/proofs/download", p2pSrv.OrderProofDownload)
	mux.HandleFunc("/p2p/order/events", p2pSrv.OrderEvents)
	mux.HandleFunc("/p2p/orders/paid", p2pSrv.MarkPaid)
	mux.HandleFunc("/p2p/orders/release", p2pSrv.ReleaseOrder)
	mux.HandleFunc("/p2p/orders/cancel", p2pSrv.CancelOrder)
	mux.HandleFunc("/p2p/orders/appeal", p2pSrv.AppealOrder)
	mux.HandleFunc("/p2p/orders/appeal/cancel", p2pSrv.CancelAppeal)
	mux.HandleFunc("/p2p/listings/cancel", p2pSrv.CancelListing)
	tradeSrv.RegisterMutationRoutes(mux)
	mux.HandleFunc("/trade/orders", tradeSrv.Orders)
	mux.HandleFunc("/trade/order-history", tradeSrv.OrderHistory)
	mux.HandleFunc("/trade/fills", tradeSrv.Fills)
	mux.HandleFunc("/trade/funding-history", tradeSrv.FundingHistory)
	mux.HandleFunc("/trade/spot-fees", tradeSrv.SpotFees)
	mux.HandleFunc("/trade/futures-fees", tradeSrv.FuturesFees)
	mux.HandleFunc("/trade/spot-buy-quote", tradeSrv.SpotBuyQuote)
	mux.HandleFunc("/trade/pnl-history", tradeSrv.PnlHistory)
	mux.HandleFunc("/trade/positions", tradeSrv.Positions)
	mux.HandleFunc("/trade/balance", tradeSrv.Balance)
	mux.HandleFunc("/staking/wallet", stakingSrv.WalletBalance)
	mux.HandleFunc("/staking/wallet/fund", stakingSrv.FundWallet)
	mux.HandleFunc("/staking/wallet/unfund", stakingSrv.UnfundWallet)
	mux.HandleFunc("/staking/stake", stakingSrv.Stake)
	mux.HandleFunc("/staking/redeem", stakingSrv.Redeem)
	mux.HandleFunc("/staking/positions", stakingSrv.Positions)
	mux.HandleFunc("/staking/history", stakingSrv.History)

	rewards := &api.Rewards{Server: srv, Pool: pool}
	mux.HandleFunc("/rewards", rewards.Public)
	mux.HandleFunc("/admin/rewards", rewards.Admin)
	mux.HandleFunc("/sip/plans", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			sipSwpSrv.ListPlans(w, r)
			return
		}
		sipSwpSrv.CreatePlan(w, r)
	})
	mux.HandleFunc("/sip/plans/get", sipSwpSrv.GetPlan)
	mux.HandleFunc("/sip/plans/executions", sipSwpSrv.ListExecutions)
	mux.HandleFunc("/sip/plans/pause", sipSwpSrv.PausePlan)
	mux.HandleFunc("/sip/plans/resume", sipSwpSrv.ResumePlan)
	mux.HandleFunc("/sip/plans/cancel", sipSwpSrv.CancelPlan)
	mux.HandleFunc("/bi2x/price", feeSrv.Price)
	mux.HandleFunc("/fees/tiers", feeSrv.Tiers)
	mux.HandleFunc("/fees/my-subscription", feeSrv.MySubscription)
	mux.HandleFunc("/fees/subscribe", feeSrv.Subscribe)
	mux.HandleFunc("/referral/me", referralSrv.MyReferral)
	mux.HandleFunc("/affiliate/me", referralSrv.MyAffiliateLinks)
	mux.HandleFunc("/admin/referral-config", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			referralSrv.AdminReferralConfig(w, r)
		} else {
			referralSrv.AdminSetReferralConfig(w, r)
		}
	})
	mux.HandleFunc("/admin/affiliate-links", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			referralSrv.AdminAffiliateLinks(w, r)
		} else {
			referralSrv.AdminCreateAffiliateLink(w, r)
		}
	})
	mux.HandleFunc("/admin/affiliate-links/active", referralSrv.AdminSetAffiliateLinkActive)
	mux.HandleFunc("/admin/fee-revenue", referralSrv.AdminFeeRevenue)
	mux.HandleFunc("/admin/fees", feeSrv.AdminFees)
	mux.HandleFunc("/admin/fees/set", feeSrv.AdminSetFee)
	mux.HandleFunc("/admin/fees/subscriptions", feeSrv.AdminFeeSubscriptions)
	// BI2X chart datafeed proxy: the feed server sends no CORS header, so the
	// frontend's TradingView UDF adapter points here instead of at the feed's
	// own domain — see internal/api/bi2xchart.go's package doc for the why.
	mux.HandleFunc("/bi2x-chart/", api.BI2XChartProxy(slog.Default()))
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	})

	origin := os.Getenv("CORS_ORIGIN")
	if origin == "" {
		origin = "http://localhost:5173"
	}

	port := os.Getenv("PORT")
	if port == "" {
		port = "8081"
	}

	// Rate limiting, innermost so it sees the real client IP (via srv's
	// trusted-proxy-aware clientIP) before CORS/logging wrap the request.
	// Without this, /auth/nonce could be flooded to exhaust the shared nonce
	// cache and /admin/login was brute-forceable with no backoff.
	limiter := api.NewRateLimiter(srv.ClientIP)
	httpSrv := &http.Server{
		Addr:         ":" + port,
		Handler:      api.CORS(origin, limiter.Middleware(api.MaxBodyLimit(mux))),
		ReadTimeout:  15 * time.Second,
		WriteTimeout: 30 * time.Second,
		IdleTimeout:  120 * time.Second,
	}

	go func() {
		slog.Info("dex-backend listening", "port", port)
		if err := httpSrv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			slog.Error("server error", "err", err)
			os.Exit(1)
		}
	}()

	<-ctx.Done()
	slog.Info("shutting down")
	shutdownCtx, cancelShutdown := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancelShutdown()
	_ = httpSrv.Shutdown(shutdownCtx)
	tradeSrv.CloseStandardFuturesV2Gateway()
}

func parseAdminAddresses(raw string) map[string]bool {
	admins := map[string]bool{}
	for _, addr := range strings.Split(raw, ",") {
		addr = strings.ToLower(strings.TrimSpace(addr))
		if addr != "" {
			admins[addr] = true
		}
	}
	return admins
}
