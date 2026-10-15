package repo

import "testing"

func TestP2PCatalogIsConsistent(t *testing.T) {
	if len(P2PCatalog()) != 12 {
		t.Fatalf("expected 12 countries, got %d", len(P2PCatalog()))
	}
	seenCurrency := map[string]bool{}
	for _, country := range P2PCatalog() {
		if country.Code == "" || country.Currency == "" || country.Symbol == "" || len(country.Methods) == 0 {
			t.Fatalf("incomplete country: %+v", country)
		}
		if seenCurrency[country.Currency] {
			t.Fatalf("currency %s listed twice", country.Currency)
		}
		seenCurrency[country.Currency] = true
		for _, method := range country.Methods {
			var hasName, hasIdentifier bool
			for _, field := range method.Fields {
				switch field.Key {
				case "accountName":
					hasName = field.Required
				case "identifier":
					hasIdentifier = field.Required
				}
			}
			if !hasName || !hasIdentifier {
				t.Errorf("%s (%s) must require accountName and identifier", method.ID, country.Code)
			}
			if p2pMethodFiat[method.ID] != country.Currency {
				t.Errorf("%s maps to %q, want %q", method.ID, p2pMethodFiat[method.ID], country.Currency)
			}
		}
	}
	// Legacy India method IDs must keep working so existing ads/accounts stay valid.
	for _, id := range []string{"UPI", "Bank Transfer", "NEFT", "IMPS", "MPESN"} {
		if p2pMethodFiat[id] != "INR" {
			t.Errorf("legacy method %s should be INR, got %q", id, p2pMethodFiat[id])
		}
	}
}

func TestP2PMethodsCurrency(t *testing.T) {
	if c, err := p2pMethodsCurrency([]string{"UPI", "NEFT"}); err != nil || c != "INR" {
		t.Fatalf("UPI+NEFT = %q, %v", c, err)
	}
	if _, err := p2pMethodsCurrency([]string{"UPI", "Raast"}); err == nil {
		t.Fatal("mixing INR and PKR methods must fail")
	}
	if _, err := p2pMethodsCurrency([]string{"Nope"}); err == nil {
		t.Fatal("unknown method must fail")
	}
	if _, err := p2pMethodsCurrency(nil); err == nil {
		t.Fatal("empty method list must fail")
	}
}

func TestValidateP2PPaymentFields(t *testing.T) {
	good := []struct {
		method string
		in     map[string]string
	}{
		{"UPI", map[string]string{"accountName": "Asha Rao", "identifier": "asha@okbank"}},
		{"IMPS", map[string]string{"accountName": "Asha Rao", "bankName": "HDFC", "identifier": "123456789012", "ifsc": "hdfc0001234"}},
		{"Raast", map[string]string{"accountName": "Ali Khan", "identifier": "03001234567", "bankName": "HBL"}},
		{"bKash", map[string]string{"accountName": "Rahim", "identifier": "01712345678", "walletType": "Personal"}},
		{"Bank Transfer BD", map[string]string{"accountName": "Rahim", "bankName": "Brac", "identifier": "1234567890", "branch": "Gulshan", "routingNumber": "060261234"}},
		{"Bank Transfer AE", map[string]string{"accountName": "Omar", "bankName": "ENBD", "identifier": "AE07 0331 2345 6789 0123 456"}},
		{"PayNow", map[string]string{"accountName": "Li Wei", "proxyType": "Mobile", "identifier": "+6591234567", "bankName": "DBS"}},
		{"DuitNow", map[string]string{"accountName": "Aminah", "paymentType": "Mobile number", "identifier": "0123456789", "bankName": "Maybank"}},
		{"Faster Payments", map[string]string{"accountName": "Jo Smith", "bankName": "Barclays", "sortCode": "12-34-56", "identifier": "12345678"}},
		{"PromptPay", map[string]string{"accountName": "Somchai", "proxyType": "Mobile", "identifier": "0812345678", "bankName": "KBank"}},
		{"SEPA Instant", map[string]string{"accountName": "Luca Rossi", "identifier": "IT60 X054 2811 1010 0000 0123 456"}},
		{"ACH", map[string]string{"accountName": "Sam Lee", "bankName": "Chase", "routingNumber": "021000021", "identifier": "123456789", "accountType": "Checking"}},
		{"Alipay", map[string]string{"accountName": "Wang Fang", "identifier": "wang@example.com"}},
		{"FPS", map[string]string{"accountName": "Chan", "fpsIdType": "Mobile", "identifier": "91234567", "bankName": "HSBC"}},
		{"Bank Transfer HK", map[string]string{"accountName": "Chan", "bankName": "HSBC", "identifier": "123456789012", "bankCode": "004", "branchCode": "123"}},
	}
	for _, tc := range good {
		if _, err := validateP2PPaymentFields(tc.method, tc.in); err != nil {
			t.Errorf("%s: unexpected error: %v", tc.method, err)
		}
	}

	bad := []struct {
		name   string
		method string
		in     map[string]string
	}{
		{"UPI without @", "UPI", map[string]string{"accountName": "Asha", "identifier": "ashabank"}},
		{"missing holder", "UPI", map[string]string{"identifier": "asha@bank"}},
		{"bad IFSC", "NEFT", map[string]string{"accountName": "Asha", "bankName": "HDFC", "identifier": "123456789", "ifsc": "BAD"}},
		{"IBAN wrong country", "Bank Transfer AE", map[string]string{"accountName": "Omar", "bankName": "ENBD", "identifier": "GB82WEST12345698765432"}},
		{"bad select option", "PayNow", map[string]string{"accountName": "Li", "proxyType": "Fax", "identifier": "91234567", "bankName": "DBS"}},
		{"routing too short", "ACH", map[string]string{"accountName": "Sam", "bankName": "Chase", "routingNumber": "123", "identifier": "123456789", "accountType": "Checking"}},
		{"unexpected field", "UPI", map[string]string{"accountName": "Asha", "identifier": "a@b.c", "evil": "x"}},
		{"unknown method", "Venmo", map[string]string{"accountName": "Asha", "identifier": "a"}},
	}
	for _, tc := range bad {
		if _, err := validateP2PPaymentFields(tc.method, tc.in); err == nil {
			t.Errorf("%s: expected an error", tc.name)
		}
	}

	// Normalization: IFSC upper-cased, IBAN stripped + upper-cased.
	out, err := validateP2PPaymentFields("IMPS", map[string]string{"accountName": "A B", "bankName": "HDFC", "identifier": "123 456 7890", "ifsc": "hdfc0001234"})
	if err != nil || out["ifsc"] != "HDFC0001234" || out["identifier"] != "1234567890" {
		t.Errorf("normalization failed: %v %v", out, err)
	}
}

func TestNormalizeP2PPrice(t *testing.T) {
	for _, ok := range []string{"100", "100.5", " 0.00000001 ", "3.67", "280.12345678"} {
		if _, err := normalizeP2PPrice(ok); err != nil {
			t.Errorf("%q should be valid: %v", ok, err)
		}
	}
	for _, bad := range []string{"", "0", "0.0", "-1", "abc", "1e3", "1,5", "1.123456789", "+5"} {
		if _, err := normalizeP2PPrice(bad); err == nil {
			t.Errorf("%q should be rejected", bad)
		}
	}
}

func TestP2PSupportedCurrencies(t *testing.T) {
	got := P2PSupportedCurrencies()
	if len(got) != 12 || got[0] != "INR" {
		t.Fatalf("unexpected currencies: %v", got)
	}
}
