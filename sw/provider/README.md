# sw/provider

The OpenSSL 3 provider that offloads ML-KEM-768 to the card (ss 8). X25519
stays in OpenSSL's software on the CPU, and ML-KEM's random seeds come from
`getrandom()` and travel in each job descriptor: the card has no random source.
Apache-2.0, like OpenSSL 3. Empty until then.
