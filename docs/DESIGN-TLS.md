# TLS written in Yerux: feasibility and design

**Status: Experimental. There is no TLS yet.** Phase 1 (below) adds primitives to `std.crypto`; nothing speaks TLS
and nothing here has had an independent security review.

[TLS_PLAN.md](TLS_PLAN.md) recommends binding the system's TLS library for anything that faces a network, and that
recommendation stands. This document answers a different question: what it takes to write TLS 1.3 in Yerux, and
which parts can be done safely.

## Verdict

| Part | Feasible? | Why |
| --- | --- | --- |
| HKDF, ChaCha20-Poly1305, X25519 | yes, done | additions, multiplications and `__and`; no tables, no secret branches |
| Verifying certificates (RSA, ECDSA P-256, SHA-384) | yes, with work | only public data: correctness matters, timing does not |
| A TLS 1.3 client for trusted experiments | yes, with work | the hard part is strict parsing and certificate validation |
| AES-GCM | no | without AES and carry-less multiply instructions or bit operators it needs tables indexed by secrets, which leak through the cache |
| A server, or client certificates | not yet | signing with a long-lived key needs constant-time code that can be trusted and reviewed |

## What exists and what is missing

| Primitive | State |
| --- | --- |
| SHA-256, HMAC-SHA-256 | `std.hash` |
| PBKDF2, random bytes (getrandom), constant-time comparison | `std.crypto` |
| SHA-1 | `std.crypto`; not for TLS |
| HKDF-SHA-256, ChaCha20, Poly1305, ChaCha20-Poly1305, X25519 | `std.crypto`, **phase 1** |
| HKDF-Expand-Label and the TLS 1.3 key schedule | missing |
| SHA-384, SHA-512 | missing |
| RSA PKCS#1 v1.5 and PSS verification, ECDSA P-256 verification (big integers) | missing |
| Ed25519, ECDSA signing, RSA signing | missing |
| AES-GCM, P-256 key exchange | missing (see above) |
| DER and X.509 parsing, chain building, name checks, system trust store | missing |
| Record layer, handshake, alerts, SNI, ALPN | missing |

## Minimum scope

1. **Client, TLS 1.3 only**: `TLS_CHACHA20_POLY1305_SHA256`, X25519, server certificates signed with RSA-PSS,
   RSA PKCS#1 (inside the chain) or ECDSA P-256. No 0-RTT, no resumption, no client certificates, no renegotiation.
2. **Server**, later and only after the decision in phase 6.

This is **not** a conforming TLS 1.3 implementation: RFC 8446 section 9.1 requires `TLS_AES_128_GCM_SHA256` and
secp256r1 key exchange. A peer that offers only those cannot be reached. Most public servers also offer ChaCha20
and X25519, but that has to be measured, not assumed.

## Security risks

**Constant time.**
- No compiler or processor guarantees it. The code avoids secret-dependent branches and addresses, and relies on
  the backend turning divisions by powers of two below 2^32 into shifts. A remainder by `4294967296` is compiled
  into a division instruction, whose time depends on the value: the primitives and SHA-256 use `__and` instead.
- `build --direct` emits division instructions for these operations: **not constant time**. Only the default
  x86-64 backend was inspected (disassembly, by hand). AArch64 was not.
- Nothing in the toolchain checks this. A change in code generation could silently break it. Phase 2 must add a
  test that fails on a division instruction in these functions.
- Multiplication is assumed to take constant time, which is not true on every processor.

**Secrets in memory.** Keys and shared secrets live in `String`s that are not wiped when freed.

**Certificate validation** is where home-made TLS usually fails. It must, with no switch to turn it off: verify
every signature up to a trusted root; check validity dates, basic constraints, path length, key usage and
`serverAuth`; reject unknown critical extensions; match the host name against subject alternative names only
(never the common name), with wildcards covering one whole label. Name constraints are honoured or the chain is
refused. Without revocation checking a stolen certificate works until it expires: this has to be said to users.

**SNI and names.** The name sent in SNI must be the one verified. An IP address is not sent in SNI and is matched
against IP alternative names.

**Protocol.** Strict state machine; no downgrade to older versions (check the sentinel in ServerHello.random);
verify Finished in constant time; bound every length; never reuse a nonce (sequence number limits, KeyUpdate);
one uniform alert on decryption failure; limits on handshake size and time.

**Hostile input.** DER and handshake parsers take attacker data: bounds checks, depth limits, fuzzing.

## Phases

| Phase | Content | Done when |
| --- | --- | --- |
| 1 (done) | HKDF, ChaCha20-Poly1305, X25519 | RFC 5869, 8439 and 7748 vectors: `tests/std_crypto_tls.yx` |
| 2 | key schedule, record layer, automatic check for division instructions | RFC 8448 traces |
| 3 | SHA-384/512, RSA and ECDSA P-256 verification | NIST and Project Wycheproof vectors |
| 4 | DER, X.509, chain and name validation | a test authority with good and bad chains; fuzzing |
| 5 | client handshake as `std.tls`, Experimental | interoperability with independent servers; negative tests |
| 6 | decide on a server | independent review of phases 1 to 5 first |

Recommendation: stop after phase 1 unless the project needs TLS without any system library, and will pay for an
external review before anyone relies on it.

## Phase 1 API

All values are raw bytes in a `String`.

```
crypto.hkdf_sha256_extract(salt, input) -> String
crypto.hkdf_sha256_expand(prk, info, length) -> String
crypto.chacha20_poly1305_seal(key, nonce, aad, plaintext) -> String
crypto.chacha20_poly1305_open(key, nonce, aad, sealed) -> Option<String>
crypto.x25519_public_key(private_key) -> String
crypto.x25519(private_key, peer_public_key) -> Option<String>
crypto.chacha20_xor(key, nonce, counter, data) -> String     // building block, no authentication
crypto.poly1305(one_time_key, message) -> String             // building block, one message per key
```

Keys are 32 bytes and nonces 12; another size is a panic (a mistake in the program, not bad input).

With `build --direct`, the local arrays of the field arithmetic live in the stack frame, so repeated X25519
operations do not grow the memory. That backend still never frees other heap values (strings, lists, structs).
