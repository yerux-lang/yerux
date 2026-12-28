# TLS written in Yerux: feasibility and design

**Status: Experimental. There is no TLS written in Yerux yet.** The phases done so far add primitives, signature
verification and a certificate reader; nothing here speaks TLS and nothing here has had an independent security
review. For TLS over the system's OpenSSL, see [TLS.md](TLS.md).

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
| SHA-384, SHA-512 | `std.hash`, **phase 2** |
| RSA PKCS#1 v1.5 and PSS verification, ECDSA P-256 verification | `std.signature`, **phase 2** |
| Ed25519, ECDSA signing, RSA signing | missing |
| AES-GCM, P-256 key exchange | missing (see above) |
| DER and X.509 parsing of one certificate, check of one signature | `std.x509`, **phase 3** |
| Chain building and validation, name checks, system trust store | missing |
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
- `tests/const_time.sh` fails if the functions of `std.hash` and `std.crypto` that handle secrets hold a division
  instruction (x86-64, default backend). It does not detect secret-dependent branches or addresses.
- `std.signature` and `std.x509` handle only public data and are **not** constant time. Their arithmetic must not be
  reused for signing or key exchange.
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
| 2 (done) | SHA-384/512, RSA and ECDSA P-256 verification, check for division instructions | NIST examples, Project Wycheproof: `tests/std_signature.yx`, `tests/const_time.sh` |
| 3 (done) | DER and X.509 reader for one certificate | certificates from an independent implementation and hostile encodings: `tests/std_x509.yx` |
| 4 | key schedule, record layer, chain and name validation | RFC 8448 traces; a test authority with good and bad chains; fuzzing |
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

## Phase 2 and 3 API

```
hash.sha384(data) -> String                                  // hexadecimal, as sha256
hash.sha512(data) -> String
signature.ecdsa_p256_verify(public_key, hash_name, message, der_signature) -> Bool
signature.rsa_pkcs1_verify(modulus, exponent, hash_name, message, signature) -> Bool
signature.rsa_pss_verify(modulus, exponent, hash_name, message, signature) -> Bool
x509.parse(der) -> Result<x509.Certificate, String>
x509.signature_verifies(certificate, issuer) -> Bool         // one signature, NOT chain validation
```

`hash_name` is `"sha256"`, `"sha384"` or `"sha512"`. RSA keys are 2048 to 8192 bits with an exponent of at most 32 bits;
PSS takes a salt as long as the digest. ECDSA takes uncompressed P-256 points and strict DER signatures.

Limits of the certificate reader: version 3 only, DER only (no PEM), at most 65535 bytes; RSA and P-256 keys are
read (other keys give an empty `key_type`); unknown critical extensions and name constraints refuse the certificate.
Names are compared as bytes. Nothing checks dates, trust, key usage, host names or revocation: that is phase 4, and
until then a `Certificate` must not be used to trust a peer.

## Proposal: give the language TLS through the system

Phase 1 (Linux client and server) is implemented as `std.tls` and `std.https` ([TLS.md](TLS.md)), with two
differences from what follows: there is no connection trait yet, so that existing programs compile to the same
binaries, and the server has its own worker pool. The rest is a proposal to be decided. It extends [TLS_PLAN.md](TLS_PLAN.md) to Windows. The TLS written
in Yerux above stays what it is: primitives for experiments, never the transport of `std.tls`.

**Shape.** One module, `std.tls`, with the same interface on every system; only programs that import it carry the
dependency. `tls.connect(addr, name)` verifies the chain and the name and has no switch to turn that off; a server
takes an `Identity` loaded from files. A connection implements the same read/write trait as `std.net.TcpStream`.

| System | Library | How it is reached |
| --- | --- | --- |
| Linux x86-64 (first) | OpenSSL 3, `libssl.so.3` | `extern` declarations with `link "libssl.so.3"` ([FFI.md](FFI.md)) |
| Windows x86-64 | SChannel (`secur32.dll`), certificates through `crypt32.dll` | loaded from the system directory at run time, as Winsock is today |
| Linux AArch64 | OpenSSL 3 | after x86-64, when its FFI is exercised |
| macOS | to be decided (Apple's C interface for new code is callback based; shipping OpenSSL is the alternative) | last |

**Order of work.** (1) the connection trait, with no change of behaviour; (2) Linux client, then server; (3) Windows
client: handshake loop over `InitializeSecurityContextW`, records with `EncryptMessage` / `DecryptMessage`, trust and
name check by the system; (4) Windows server, which also needs the key: SChannel takes it from a certificate store,
so the first version would accept a PKCS#12 file (`PFXImportCertStore`) rather than PEM.

**What has to exist first.** The PE backend resolves a closed set of system functions: every SChannel and `crypt32`
function has to be added to it, together with the structures they take (nested buffers passed by address), which
`extern` cannot describe on Windows today. That is the larger part of the Windows work.

**Risks.**

- *A binding that does not verify.* Forgetting the host name check, or ignoring a verification result, gives a
  connection that looks encrypted and accepts any server. Negative tests (expired, self-signed, wrong name, unknown
  authority) are part of the definition of done on each system.
- *Unsafe boundary.* Buffers and lengths cross into foreign code; a wrong length is memory corruption that the
  language cannot catch. The `unsafe` code stays inside `std.tls`, and partial records and renegotiation
  (`SEC_I_RENEGOTIATE`, TLS 1.3 session tickets) are fuzzed with a hostile peer.
- *Different behaviour per system.* Versions, ciphers and trust stores are the system's. TLS 1.3 in SChannel needs
  Windows Server 2022 or Windows 11; earlier systems get TLS 1.2. The minimum is 1.2 everywhere.
- *A missing library.* On Linux a program that imports `std.tls` needs `libssl.so.3` to start; the message must say so.
- *Maintenance.* Security fixes arrive with the system, which is the reason for this choice; bundling a library
  would make every fix a Yerux release.
- *Promises.* `std.tls` stays Experimental until it has had a review by someone who did not write it.
