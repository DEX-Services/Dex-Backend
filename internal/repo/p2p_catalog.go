package repo

import (
	"fmt"
	"regexp"
	"strings"
)

// P2P country / currency / payment-method catalog.
//
// This is the single source of truth for which fiat currencies P2P supports,
// which payment methods belong to each, and which fields a user must fill in
// to receive money through each method. The frontend renders its forms from
// GET /p2p/catalog (see api.P2PServer.Catalog), and UpsertPaymentAccount
// validates against the exact same definitions, so the two can never drift.
//
// Method IDs are the strings stored in p2p_payment_accounts.method,
// p2p_listings.payment_methods and p2p_orders.payment_method. The original
// India methods keep their original IDs ("UPI", "Bank Transfer", ...) so
// existing rows stay valid; every other country's generic bank transfer gets a
// country suffix ("Bank Transfer PK", ...) so IDs remain globally unique and
// the (user_id, method) unique key keeps working unchanged. The ID doubles as
// the display label.
//
// A field's Key decides where its value is stored:
//
//	accountName -> account_name        identifier -> account_identifier
//	bankName    -> bank_name           ifsc       -> ifsc_code
//	anything else -> the `details` JSONB column
type P2PField struct {
	Key         string   `json:"key"`
	Label       string   `json:"label"`
	Placeholder string   `json:"placeholder,omitempty"`
	Required    bool     `json:"required"`
	Pattern     string   `json:"pattern,omitempty"`
	Hint        string   `json:"hint,omitempty"` // shown when Pattern fails
	Options     []string `json:"options,omitempty"`
	Upper       bool     `json:"upper,omitempty"`       // normalize to upper case before validating
	StripSpaces bool     `json:"stripSpaces,omitempty"` // drop spaces and dashes before validating
	MaxLen      int      `json:"maxLen,omitempty"`      // default 100

	re *regexp.Regexp
}

type P2PMethod struct {
	ID     string     `json:"id"`
	Fields []P2PField `json:"fields"`
}

type P2PCountry struct {
	Code     string      `json:"code"`
	Name     string      `json:"name"`
	Currency string      `json:"currency"`
	Symbol   string      `json:"symbol"`
	Methods  []P2PMethod `json:"methods"`
}

func fld(key, label string, required bool) P2PField {
	return P2PField{Key: key, Label: label, Required: required}
}

func (fl P2PField) pat(pattern, hint string) P2PField {
	fl.Pattern, fl.Hint = pattern, hint
	return fl
}
func (fl P2PField) ph(placeholder string) P2PField  { fl.Placeholder = placeholder; return fl }
func (fl P2PField) opts(options ...string) P2PField { fl.Options = options; return fl }
func (fl P2PField) upper() P2PField                 { fl.Upper = true; return fl }
func (fl P2PField) strip() P2PField                 { fl.StripSpaces = true; return fl }

var (
	holderName = fld("accountName", "Account holder name", true)
	mobileRe   = `^\+?\d{7,15}$`
	ibanRe     = `^[A-Z]{2}\d{2}[A-Z0-9]{10,30}$`
	bicRe      = `^[A-Z]{4}[A-Z]{2}[A-Z0-9]{2}([A-Z0-9]{3})?$`
)

func mobileField(label string) P2PField {
	return fld("identifier", label, true).pat(mobileRe, "Enter the registered mobile number (digits only, 7-15 digits)").strip().ph("e.g. 03001234567")
}

// walletMethod is a mobile-wallet method: holder name + registered mobile.
func walletMethod(id string) P2PMethod {
	return P2PMethod{ID: id, Fields: []P2PField{holderName, mobileField("Registered mobile number")}}
}

// bankMethod is a plain "bank name + account number" method.
func bankMethod(id string, extra ...P2PField) P2PMethod {
	fields := []P2PField{holderName, fld("bankName", "Bank name", true), fld("identifier", "Account number", true).pat(`^[A-Za-z0-9]{4,34}$`, "Enter the account number or IBAN (letters and digits only)").strip()}
	return P2PMethod{ID: id, Fields: append(fields, extra...)}
}

var p2pCatalog = []P2PCountry{
	{Code: "IN", Name: "India", Currency: "INR", Symbol: "₹", Methods: []P2PMethod{
		{ID: "UPI", Fields: []P2PField{holderName, fld("identifier", "UPI ID / VPA", true).pat(`^[^\s@]{2,}@[^\s@]{2,}$`, "Enter a valid UPI ID, e.g. name@bank").ph("name@bank"), fld("upiApp", "UPI app name", false)}},
		indiaBank("Bank Transfer"), indiaBank("NEFT"), indiaBank("IMPS"), indiaBank("RTGS"),
		// MPESN predates this catalog; kept so existing ads/accounts stay valid.
		{ID: "MPESN", Fields: []P2PField{holderName, fld("identifier", "Payment identifier", true)}},
	}},
	{Code: "PK", Name: "Pakistan", Currency: "PKR", Symbol: "₨", Methods: []P2PMethod{
		{ID: "Raast", Fields: []P2PField{holderName, fld("identifier", "Raast ID / registered mobile number", true).pat(`^[A-Za-z0-9+._-]{4,40}$`, "Enter your Raast ID or registered mobile number").strip(), fld("bankName", "Bank or wallet provider", true), fld("iban", "IBAN / account number (where required)", false).pat(`^[A-Za-z0-9]{6,34}$`, "Enter a valid IBAN or account number").strip().upper()}},
		walletMethod("JazzCash"), walletMethod("Easypaisa"),
		bankMethod("Bank Transfer PK", fld("iban", "IBAN", false).pat(`^PK\d{2}[A-Z0-9]{20}$`, "Pakistan IBANs are 24 characters and start with PK").strip().upper()),
	}},
	{Code: "BD", Name: "Bangladesh", Currency: "BDT", Symbol: "৳", Methods: []P2PMethod{
		bdWallet("bKash"), bdWallet("Nagad"), bdWallet("Rocket"),
		bankMethod("Bank Transfer BD", fld("branch", "Branch", true), fld("routingNumber", "Routing number", true).pat(`^\d{9}$`, "Routing number must be 9 digits").strip()),
	}},
	{Code: "AE", Name: "UAE", Currency: "AED", Symbol: "د.إ", Methods: []P2PMethod{
		{ID: "Bank Transfer AE", Fields: []P2PField{holderName, fld("bankName", "Bank name", true), fld("identifier", "IBAN", true).pat(`^AE\d{21}$`, "UAE IBANs are 23 characters and start with AE").strip().upper(), fld("mobile", "Registered mobile number (where required)", false).pat(mobileRe, "Enter a valid mobile number").strip(), fld("accountCurrency", "Account currency", false).ph("AED"), fld("bic", "BIC / SWIFT (if required)", false).pat(bicRe, "Enter a valid 8 or 11 character BIC/SWIFT").strip().upper()}},
		{ID: "Aani", Fields: []P2PField{holderName, fld("identifier", "Aani ID (registered mobile or IBAN)", true).pat(`^(\+?\d{7,15}|AE\d{21})$`, "Enter the registered mobile number or an AE IBAN").strip().upper(), fld("bankName", "Bank name", true)}},
	}},
	{Code: "SG", Name: "Singapore", Currency: "SGD", Symbol: "S$", Methods: []P2PMethod{
		{ID: "PayNow", Fields: []P2PField{holderName, fld("proxyType", "PayNow proxy type", true).opts("Mobile", "NRIC/FIN", "UEN"), fld("identifier", "Proxy value", true).pat(`^[A-Za-z0-9+]{4,20}$`, "Enter the mobile number, NRIC/FIN or UEN").strip().upper(), fld("bankName", "Bank or participating provider", true)}},
		bankMethod("FAST"), bankMethod("Bank Transfer SG"),
	}},
	{Code: "MY", Name: "Malaysia", Currency: "MYR", Symbol: "RM", Methods: []P2PMethod{
		{ID: "DuitNow", Fields: []P2PField{holderName, fld("paymentType", "Payment type", true).opts("Mobile number", "NRIC", "Passport", "Business registration"), fld("identifier", "DuitNow ID / registered mobile number", true).pat(`^[A-Za-z0-9+]{4,30}$`, "Enter your DuitNow ID or registered mobile number").strip(), fld("bankName", "Bank / wallet provider", true)}},
		walletMethod("Touch 'n Go eWallet"), bankMethod("Bank Transfer MY"),
	}},
	{Code: "GB", Name: "United Kingdom", Currency: "GBP", Symbol: "£", Methods: []P2PMethod{
		ukBank("Faster Payments"), ukBank("Bank Transfer UK"),
		{ID: "PayPal", Fields: []P2PField{holderName, fld("identifier", "PayPal email", true).pat(`^[^\s@]+@[^\s@]+\.[^\s@]+$`, "Enter a valid PayPal email address")}},
	}},
	{Code: "TH", Name: "Thailand", Currency: "THB", Symbol: "฿", Methods: []P2PMethod{
		{ID: "PromptPay", Fields: []P2PField{holderName, fld("proxyType", "PromptPay ID type", true).opts("Mobile", "National ID", "Business ID"), fld("identifier", "Proxy value", true).pat(`^\d{10,15}$`, "Enter the mobile number (10 digits) or ID number (13 digits)").strip(), fld("bankName", "Bank / provider name", true)}},
		bankMethod("Bank Transfer TH"),
	}},
	{Code: "IT", Name: "Italy", Currency: "EUR", Symbol: "€", Methods: []P2PMethod{
		sepa("SEPA Transfer"), sepa("SEPA Instant"),
	}},
	{Code: "US", Name: "United States", Currency: "USD", Symbol: "$", Methods: []P2PMethod{
		usBank("ACH"), usBank("Wire Transfer"),
	}},
	{Code: "CN", Name: "China", Currency: "CNY", Symbol: "¥", Methods: []P2PMethod{
		{ID: "Alipay", Fields: []P2PField{holderName, fld("identifier", "Alipay ID (phone or email)", true).pat(`^[^\s]{4,60}$`, "Enter your Alipay phone number or email")}},
		{ID: "WeChat Pay", Fields: []P2PField{holderName, fld("identifier", "WeChat ID / registered phone", true).pat(`^[^\s]{4,60}$`, "Enter your WeChat ID or registered phone number")}},
		bankMethod("Bank Transfer CN"),
	}},
	{Code: "HK", Name: "Hong Kong", Currency: "HKD", Symbol: "HK$", Methods: []P2PMethod{
		{ID: "FPS", Fields: []P2PField{holderName, fld("fpsIdType", "FPS ID type", true).opts("Mobile", "Email", "FPS ID"), fld("identifier", "FPS identifier", true).pat(`^[^\s]{4,60}$`, "Enter your FPS mobile number, email or FPS ID"), fld("bankName", "Bank or wallet provider", true)}},
		walletMethod("PayMe"), walletMethod("AlipayHK"), walletMethod("WeChat Pay HK"),
		bankMethod("Bank Transfer HK", fld("bankCode", "Bank code", false).pat(`^\d{3}$`, "Bank code is 3 digits").strip(), fld("branchCode", "Branch code", false).pat(`^\d{3}$`, "Branch code is 3 digits").strip()),
	}},
}

func indiaBank(id string) P2PMethod {
	return P2PMethod{ID: id, Fields: []P2PField{holderName, fld("bankName", "Bank name", true), fld("identifier", "Account number", true).pat(`^\d{6,20}$`, "Account number must be 6-20 digits").strip(), fld("ifsc", "IFSC code", true).pat(`^[A-Z]{4}0[A-Z0-9]{6}$`, "Enter a valid 11-character IFSC code").strip().upper(), fld("accountType", "Account type", false).opts("Savings", "Current")}}
}

func bdWallet(id string) P2PMethod {
	return P2PMethod{ID: id, Fields: []P2PField{holderName, mobileField("Registered mobile number"), fld("walletType", "Wallet type", false).opts("Personal", "Merchant")}}
}

func ukBank(id string) P2PMethod {
	return P2PMethod{ID: id, Fields: []P2PField{holderName, fld("bankName", "Bank name", true), fld("sortCode", "Sort code", true).pat(`^\d{6}$`, "Sort code must be 6 digits").strip().ph("12-34-56"), fld("identifier", "Account number", true).pat(`^\d{8}$`, "UK account numbers are 8 digits").strip(), fld("iban", "IBAN (only if required)", false).pat(ibanRe, "Enter a valid IBAN").strip().upper(), fld("bic", "BIC (only if required)", false).pat(bicRe, "Enter a valid BIC").strip().upper()}}
}

func sepa(id string) P2PMethod {
	return P2PMethod{ID: id, Fields: []P2PField{holderName, fld("identifier", "IBAN", true).pat(`^[A-Z]{2}\d{2}[A-Z0-9]{11,30}$`, "Enter a valid IBAN, e.g. IT60X0542811101000000123456").strip().upper(), fld("bankName", "Bank name", false), fld("bic", "BIC / SWIFT (if needed)", false).pat(bicRe, "Enter a valid BIC/SWIFT").strip().upper()}}
}

func usBank(id string) P2PMethod {
	return P2PMethod{ID: id, Fields: []P2PField{holderName, fld("bankName", "Bank name", true), fld("routingNumber", "Routing number", true).pat(`^\d{9}$`, "Routing number must be 9 digits").strip(), fld("identifier", "Account number", true).pat(`^\d{4,17}$`, "Account number must be 4-17 digits").strip(), fld("accountType", "Account type", true).opts("Checking", "Savings")}}
}

var (
	p2pMethodByID   = map[string]*P2PMethod{}
	p2pMethodFiat   = map[string]string{}
	p2pCurrencies   = map[string]bool{}
	p2pCurrencyList []string
)

func init() {
	for ci := range p2pCatalog {
		country := &p2pCatalog[ci]
		if !p2pCurrencies[country.Currency] {
			p2pCurrencies[country.Currency] = true
			p2pCurrencyList = append(p2pCurrencyList, country.Currency)
		}
		for mi := range country.Methods {
			method := &country.Methods[mi]
			if _, dup := p2pMethodByID[method.ID]; dup {
				panic("duplicate P2P payment method id: " + method.ID)
			}
			p2pMethodByID[method.ID] = method
			p2pMethodFiat[method.ID] = country.Currency
			for fi := range method.Fields {
				field := &method.Fields[fi]
				if field.Pattern != "" {
					field.re = regexp.MustCompile(field.Pattern)
				}
			}
		}
	}
}

// P2PCatalog returns every supported country with its currency and methods.
func P2PCatalog() []P2PCountry { return p2pCatalog }

func isSupportedP2PCurrency(currency string) bool { return p2pCurrencies[currency] }

// p2pMethodsCurrency returns the single fiat currency every method in the
// list belongs to. An ad (and its price) is denominated in exactly one
// currency, so mixing e.g. UPI and Raast in one ad is rejected.
func p2pMethodsCurrency(methods []string) (string, error) {
	currency := ""
	for _, method := range methods {
		c, ok := p2pMethodFiat[method]
		if !ok {
			return "", fmt.Errorf("unsupported payment method %q", method)
		}
		if currency != "" && c != currency {
			return "", fmt.Errorf("an ad can only use payment methods from one country/currency (%s and %s were selected)", currency, c)
		}
		currency = c
	}
	if currency == "" {
		return "", fmt.Errorf("select at least one payment method")
	}
	return currency, nil
}

func normalizeP2PFieldValue(field P2PField, value string) string {
	value = strings.TrimSpace(value)
	if field.StripSpaces {
		value = strings.NewReplacer(" ", "", "-", "").Replace(value)
	}
	if field.Upper {
		value = strings.ToUpper(value)
	}
	return value
}

// validateP2PPaymentFields checks the submitted fields against the method's
// definition and returns the normalized values keyed by field key. Unknown
// keys are rejected so details can't be used to smuggle arbitrary data.
func validateP2PPaymentFields(method string, input map[string]string) (map[string]string, error) {
	def, ok := p2pMethodByID[method]
	if !ok {
		return nil, fmt.Errorf("unsupported payment method %q", method)
	}
	known := make(map[string]bool, len(def.Fields))
	out := make(map[string]string, len(def.Fields))
	for _, field := range def.Fields {
		known[field.Key] = true
		maxLen := field.MaxLen
		if maxLen == 0 {
			maxLen = 100
		}
		if field.Key == "identifier" {
			maxLen = 200
		}
		value := normalizeP2PFieldValue(field, input[field.Key])
		if value == "" {
			if field.Required {
				return nil, fmt.Errorf("%s is required", field.Label)
			}
			continue
		}
		if len(value) > maxLen {
			return nil, fmt.Errorf("%s must be at most %d characters", field.Label, maxLen)
		}
		if field.Key == "accountName" && len(value) < 2 {
			return nil, fmt.Errorf("account name must be 2-100 characters")
		}
		if len(field.Options) > 0 {
			valid := false
			for _, option := range field.Options {
				if option == value {
					valid = true
					break
				}
			}
			if !valid {
				return nil, fmt.Errorf("%s must be one of: %s", field.Label, strings.Join(field.Options, ", "))
			}
		}
		if field.re != nil && !field.re.MatchString(value) {
			hint := field.Hint
			if hint == "" {
				hint = "invalid value"
			}
			return nil, fmt.Errorf("%s: %s", field.Label, hint)
		}
		out[field.Key] = value
	}
	for key := range input {
		if !known[key] && strings.TrimSpace(input[key]) != "" {
			return nil, fmt.Errorf("unexpected field %q for %s", key, method)
		}
	}
	return out, nil
}
