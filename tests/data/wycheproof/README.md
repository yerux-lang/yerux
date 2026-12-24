# Project Wycheproof vectors

From https://github.com/C2SP/wycheproof, directory `testvectors_v1` (Apache License 2.0, see `LICENSE`), retrieved on
2026-12-24. Each `*_test.json` was rewritten as one line per item: `A <scheme> <hash>`, `K <key> <exponent>` and
`C <tcId> <result> <message> <signature>`, in hexadecimal, `-` when empty. Nothing else was changed.

`tests/std_signature.yx` reads these three files; it also takes other converted files as arguments.
