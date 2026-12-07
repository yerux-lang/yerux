# `std.unicode`

Unicode scalar helpers for broad letter/decimal/whitespace checks, approximate terminal cell widths, and a small Latin NFC composition subset. `is_letter` and `is_number` use curated ranges rather than the complete Unicode Character Database; normalization is intentionally limited. Test: `tests/unicode_basic.yx`, `tests/std_unicode.yx`.

**Coverage gap**: `is_letter` does not cover the main CJK Unified Ideographs block (U+4E00–U+9FFF); it covers Latin, Greek, Cyrillic, Indic scripts, Hangul syllables and Extension B. If you need CJK letter detection, check `c.to_int() >= 0x4E00 && c.to_int() <= 0x9FFF` directly.
