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
