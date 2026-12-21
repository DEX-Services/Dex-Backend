package futuresv2wire

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

func TestNativeSyntheticBI2XResidualReceiptWireV2(t *testing.T) {
	// Deterministic synthetic keys are test vectors, never runtime credentials.
	signerSeed := sha256.Sum256([]byte("fixture only recovery key"))
	observerSeed := sha256.Sum256([]byte("fixture only Kafka observer key"))
	signer := ed25519.NewKeyFromSeed(signerSeed[:])
	observer := ed25519.NewKeyFromSeed(observerSeed[:])
	digest := func(s string) string {
		h := sha256.Sum256([]byte(s))
		return hex.EncodeToString(h[:])
	}
	jsonBytes := func(v any) []byte {
		t.Helper()
		b, e := json.Marshal(v)
		if e != nil {
			t.Fatal(e)
		}
		return b
	}
	sign := func(k ed25519.PrivateKey, domain string, raw []byte) []byte {
		return ed25519.Sign(k, append([]byte(domain), raw...))
	}
	sc := BI2XResidualScopeV2{"fixture-release", 11, "BI2X-BI2XUSD", "BI2XUSD", "fixture-writer", 9, "fixture-native-checkpoint", 17}
	leg := func(name string) BI2XResidualLegV2 {
		return BI2XResidualLegV2{"fixture-" + name + "-lot", "book-" + digest(name+"-opening"), 1, 2,
			digest(name + "-version-1"), digest(name + "-version-2")}
	}
	v := BI2XResidualRecoveryV2{2, BI2XResidualSliceV2, sc, "partial-posted-" + digest("slice"), "fixture-slice-trade", "fixture-signer",
		digest("candidate"), digest("command"), digest("approval"), digest("receipt"), digest("cash-head"), leg("long"), leg("short")}
	p := BI2XResidualObserverPinsV2{BI2XResidualRecoveryPinsV2{sc, v.SignerRef, signer.Public().(ed25519.PublicKey), v.ReceiptSHA256},
		"fixture-receiver", "fixture-destination", "fixture-cluster-v2", "bitdx-v2-execution-bi2x-fixture", observer.Public().(ed25519.PublicKey), 21}
	obs := func(v BI2XResidualRecoveryV2, raw []byte, p BI2XResidualObserverPinsV2) BI2XResidualObservationV2 {
		return BI2XResidualObservationV2{2, v.Scope, v.Kind, v.EffectID, v.TradeID, v.ReceiptSHA256, digest(string(raw)), p.ObserverRef,
			p.DestinationRef, p.ClusterID, p.Topic, 0, 25, p.DispatchNo}
	}
	raw := jsonBytes(v)
	sig := sign(signer, BI2XResidualRecoveryDomainV2, raw)
	proof := obs(v, raw, p)
	proofRaw := jsonBytes(proof)
	att := sign(observer, BI2XResidualObserverDomainV2, proofRaw)
	if got, e := VerifyBI2XResidualRecoveryV2(raw, sig, p.Recovery); e != nil || got != v {
		t.Fatal("exact synthetic slice recovery signature failed", e)
	}
	if got, e := VerifyBI2XResidualObservationV2(raw, sig, proofRaw, att, p); e != nil || got != proof {
		t.Fatal("exact synthetic slice's independent observation failed", e)
	}

	final := v
	final.Kind, final.EffectID, final.TradeID = BI2XResidualTerminalV2, "residual-close-"+digest("terminal"), "fixture-terminal-trade"
	final.Long.VersionFrom, final.Long.VersionTo = 2, 3
	final.Short.VersionFrom, final.Short.VersionTo = 2, 3
	final.Long.ChainBefore, final.Long.ChainAfter = v.Long.ChainAfter, digest("long-version-3")
	final.Short.ChainBefore, final.Short.ChainAfter = v.Short.ChainAfter, digest("short-version-3")
	final.ReceiptSHA256, final.CashHeadSHA256 = digest("terminal-receipt"), digest("terminal-cash-head")
	final.Scope.CheckpointSequence++
	final.Scope.CheckpointRef = "fixture-native-terminal-checkpoint"
	pFinal := p
	pFinal.Recovery.Scope, pFinal.Recovery.ReceiptSHA256 = final.Scope, final.ReceiptSHA256
	pFinal.DispatchNo++
	rawFinal := jsonBytes(final)
	sigFinal := sign(signer, BI2XResidualRecoveryDomainV2, rawFinal)
	oFinal := obs(final, rawFinal, pFinal)
	wFinal := jsonBytes(oFinal)
	if got, e := VerifyBI2XResidualObservationV2(rawFinal, sigFinal, wFinal, sign(observer, BI2XResidualObserverDomainV2, wFinal), pFinal); e != nil || got != oFinal {
		t.Fatal("exact synthetic terminal residual's independent observation failed", e)
	}

	// Even valid signatures do not authorize other scopes, stale checkpoints,
	// V1 receipt aliases, arbitrary same-key observations or raw broker acks.
	for _, x := range []struct {
		name string
		edit func(*BI2XResidualRecoveryV2)
	}{
		{"old full close effect", func(e *BI2XResidualRecoveryV2) { e.EffectID = "close-" + digest("legacy") }},
		{"preview effect", func(e *BI2XResidualRecoveryV2) { e.EffectID = "partial-preview-" + digest("preview") }},
		{"legacy event kind", func(e *BI2XResidualRecoveryV2) { e.Kind = "closing" }},
		{"wrong contract", func(e *BI2XResidualRecoveryV2) { e.Scope.Symbol = "BTC-BI2XUSD" }},
		{"wrong asset", func(e *BI2XResidualRecoveryV2) { e.Scope.Asset = "USDT" }},
		{"stale scope", func(e *BI2XResidualRecoveryV2) { e.Scope.CheckpointSequence-- }},
		{"wrong receipt", func(e *BI2XResidualRecoveryV2) { e.ReceiptSHA256 = digest("other receipt") }},
		{"same lot twice", func(e *BI2XResidualRecoveryV2) { e.Short.LotID = e.Long.LotID }},
		{"missing cash head", func(e *BI2XResidualRecoveryV2) { e.CashHeadSHA256 = strings.Repeat("0", 64) }},
		{"stale lot", func(e *BI2XResidualRecoveryV2) { e.Long.VersionTo = 1 }},
		{"no residual terminal", func(e *BI2XResidualRecoveryV2) {
			e.Kind, e.EffectID = BI2XResidualTerminalV2, "residual-close-"+digest("bad terminal")
		}},
	} {
		t.Run(x.name, func(t *testing.T) {
			e := v
			x.edit(&e)
			b := jsonBytes(e)
			if _, err := VerifyBI2XResidualRecoveryV2(b, sign(signer, BI2XResidualRecoveryDomainV2, b), p.Recovery); err == nil {
				t.Fatal("invalid typed recovery was accepted")
			}
		})
	}
	for i, b := range [][]byte{
		append(append([]byte{}, raw...), ' '),
		bytes.Replace(raw, []byte(`"version":2`), []byte(`"version":2,"version":2`), 1),
		append(append([]byte{}, raw...), []byte(`{}`)...),
	} {
		if _, e := VerifyBI2XResidualRecoveryV2(b, sign(signer, BI2XResidualRecoveryDomainV2, b), p.Recovery); e == nil {
			t.Fatal("alternate signed JSON encoding accepted", i)
		}
	}
	if _, err := VerifyBI2XResidualRecoveryV2(raw, sign(signer, BI2XResidualObserverDomainV2, raw), p.Recovery); err == nil {
		t.Fatal("wrong signature domain was accepted")
	}

	for _, x := range []struct {
		name string
		edit func(*BI2XResidualObservationV2, *BI2XResidualObserverPinsV2) ed25519.PrivateKey
	}{
		{"same signer key", func(o *BI2XResidualObservationV2, q *BI2XResidualObserverPinsV2) ed25519.PrivateKey {
			q.ObserverKey = q.Recovery.SignerKey
			return signer
		}},
		{"same signer identity", func(o *BI2XResidualObservationV2, q *BI2XResidualObserverPinsV2) ed25519.PrivateKey {
			o.ObserverRef, q.ObserverRef = q.Recovery.SignerRef, q.Recovery.SignerRef
			return observer
		}},
		{"other topic", func(o *BI2XResidualObservationV2, _ *BI2XResidualObserverPinsV2) ed25519.PrivateKey {
			o.Topic = "bitdx-v2-execution-bi2x-other"
			return observer
		}},
		{"other event bytes", func(o *BI2XResidualObservationV2, _ *BI2XResidualObserverPinsV2) ed25519.PrivateKey {
			o.EventSHA256 = digest("another event")
			return observer
		}},
		{"another dispatch", func(o *BI2XResidualObservationV2, _ *BI2XResidualObserverPinsV2) ed25519.PrivateKey {
			o.DispatchNo--
			return observer
		}},
		{"other partition", func(o *BI2XResidualObservationV2, _ *BI2XResidualObserverPinsV2) ed25519.PrivateKey {
			o.Partition = 9
			return observer
		}},
		{"bad observer signature", func(_ *BI2XResidualObservationV2, _ *BI2XResidualObserverPinsV2) ed25519.PrivateKey {
			return signer
		}},
	} {
		t.Run(x.name, func(t *testing.T) {
			o, q := proof, p
			k := x.edit(&o, &q)
			b := jsonBytes(o)
			if _, err := VerifyBI2XResidualObservationV2(raw, sig, b, sign(k, BI2XResidualObserverDomainV2, b), q); err == nil {
				t.Fatal("untrusted observation was accepted")
			}
		})
	}
	ack := []byte(fmt.Sprintf(`{"partition":%d,"offset":%d}`, proof.Partition, proof.Offset))
	if _, err := VerifyBI2XResidualObservationV2(raw, sig, ack, sign(observer, BI2XResidualObserverDomainV2, ack), p); err == nil {
		t.Fatal("broker ACK was misclassified as a committed observation")
	}
	t.Log("BI2X_RESIDUAL_TYPED_COMMITTED_RECOVERY_AND_INDEPENDENT_OBSERVER_WIRE_NATIVE_FIXTURE_NO_BROKER")
}
