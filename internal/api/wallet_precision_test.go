package api

import "testing"

func TestHumanToRawUnitsFuturesPrecision(t *testing.T) {
	for _, tc := range []struct{ in, want string }{
		{"498.30257305", "498302573"},
		{"0.00000099", "0"},
		{"12.5", "12500000"},
	} {
		got, err := humanToRawUnits(tc.in)
		if err != nil || got != tc.want {
			t.Fatalf("%s: got %q, %v; want %s", tc.in, got, err, tc.want)
		}
	}
	for _, input := range []string{"-1", "invalid"} {
		if _, err := humanToRawUnits(input); err == nil {
			t.Fatalf("accepted %q", input)
		}
	}
}

func TestHumanToRawUnitsBalanceBoundaries(t *testing.T) {
	for _, tc := range []struct{ input, want string }{
		{"0", "0"}, {"0.000001", "1"}, {"0.0000009", "0"},
		{"1.0000009", "1000000"}, {"123456789.123456", "123456789123456"},
	} {
		t.Run(tc.input, func(t *testing.T) {
			got, err := humanToRawUnits(tc.input)
			if err != nil || got != tc.want {
				t.Fatalf("got %q, %v; want %q", got, err, tc.want)
			}
		})
	}
	for _, input := range []string{"", "-0.0000001", "NaN", "Infinity", "1.2.3"} {
		t.Run("reject_"+input, func(t *testing.T) {
			if _, err := humanToRawUnits(input); err == nil {
				t.Fatalf("accepted %q", input)
			}
		})
	}
}
