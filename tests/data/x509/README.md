# Certificates for tests/std_x509.yx

`certificates.txt` holds one line per case: `good <name> <DER in hexadecimal>` or `refused <name> <DER>`. The good
ones were issued for this test with OpenSSL 3.5 (RSA PKCS#1 v1.5 and PSS, ECDSA P-256; the private keys were not
kept); the refused ones are either issued with an extension the reader must refuse or are hand-made alterations of
one of them.
