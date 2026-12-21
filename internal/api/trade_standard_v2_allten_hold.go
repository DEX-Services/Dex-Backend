package api

import (
	"errors"
	"strings"
)

const StandardFuturesV2AllTenHoldMode = "held-all"
const StandardFuturesV2StockNineCSV = "ADA-BI2XUSD,AVAX-BI2XUSD,BTC-BI2XUSD,DOGE-BI2XUSD,ETH-BI2XUSD,LINK-BI2XUSD,SOL-BI2XUSD,TAO-BI2XUSD,XRP-BI2XUSD"
const standardFuturesV2BI2XSymbol = "BI2X-BI2XUSD"
const StandardFuturesV2DedicatedBI2XHeldProvider = "bi2x-shared-ledger-held-v1"

func (c StandardFuturesV2GatewayRelease) legacyFootprintOnly() bool {
	return c.BI2XSymbol == "" && c.BI2XProviderKind == "" && c.BI2XApprovalRef == "" && c.BI2XHeldEvidenceSHA256 == "" && c.AllTenFenceSHA256 == "" && c.LegacyGeneration == 0
}

func (c StandardFuturesV2GatewayRelease) validateAllTenDenyOnly() ([]string, error) {
	set := errors.New("invalid separate all-ten Futures denial scope")
	if c.Version != 2 || c.Mode != StandardFuturesV2AllTenHoldMode || c.SymbolsCSV != StandardFuturesV2StockNineCSV ||
		c.BI2XSymbol != standardFuturesV2BI2XSymbol || c.BI2XProviderKind != StandardFuturesV2DedicatedBI2XHeldProvider ||
		!openingConsentRef.MatchString(c.ReleaseRef) || c.ReleaseEpoch < 1 || c.LegacyGeneration < 1 ||
		!openingConsentRef.MatchString(c.OperatorApprovalRef) || !openingConsentRef.MatchString(c.BI2XApprovalRef) ||
		c.OperatorApprovalRef == c.BI2XApprovalRef || !openingConsentDigest.MatchString(c.AllTenFenceSHA256) ||
		!openingConsentDigest.MatchString(c.BI2XHeldEvidenceSHA256) || c.AllTenFenceSHA256 == c.BI2XHeldEvidenceSHA256 ||
		c.AllTenFenceSHA256 == strings.Repeat("0", 64) || c.BI2XHeldEvidenceSHA256 == strings.Repeat("0", 64) {
		return nil, set
	}
	// These are references to independently reviewed material, not proof
	// of it. There is intentionally no mode in this format for binding a
	// client, minting consent, or opening any market.
	return append(strings.Split(StandardFuturesV2StockNineCSV, ","), standardFuturesV2BI2XSymbol), nil
}

func (s *TradeServer) allFuturesV2Held(market string) bool {
	return s.standardV2AllHeld && strings.EqualFold(strings.TrimSpace(market), "FUTURES")
}
