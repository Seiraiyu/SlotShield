// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0

// tlsgo makes TLS handshakes with Go's own TLS, X25519 and ML-KEM (standard library only), offering
// the groups that Go offers by default. It checks the certificate chain and the group, and prints the
// line that tls-gate.sh reads.
package main

import (
	"crypto/tls"
	"crypto/x509"
	"flag"
	"fmt"
	"os"
	"runtime"
)

func main() {
	addr := flag.String("addr", "127.0.0.1:8443", "server")
	ca := flag.String("ca", "", "CA certificate (PEM)")
	n := flag.Int("n", 1, "handshakes")
	flag.Parse()
	pem, err := os.ReadFile(*ca)
	roots := x509.NewCertPool()
	if err != nil || !roots.AppendCertsFromPEM(pem) {
		fmt.Fprintln(os.Stderr, "tlsgo: no CA certificate in", *ca)
		os.Exit(2)
	}
	ok, failed, group := 0, 0, "none"
	for i := 0; i < *n; i++ {
		c, err := tls.Dial("tcp", *addr, &tls.Config{RootCAs: roots, ServerName: "localhost"})
		if err != nil {
			if failed == 0 {
				fmt.Fprintln(os.Stderr, "tlsgo:", err)
			}
			failed++
			continue
		}
		s := c.ConnectionState()
		if s.Version == tls.VersionTLS13 && s.CurveID == tls.X25519MLKEM768 && len(s.VerifiedChains) > 0 {
			ok, group = ok+1, s.CurveID.String()
		} else {
			failed++
		}
		c.Close()
	}
	fmt.Printf("TLS_RESULT client=%s handshakes=%d failed=%d group=%s\n", runtime.Version(), ok, failed, group)
	if failed > 0 {
		os.Exit(1)
	}
}
