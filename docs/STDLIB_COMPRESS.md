# `std.compress`

`std.compress` has gzip, and an older byte-oriented run-length encoding (RLE).

## gzip

- `compress.gzip(input: view String) -> String` makes a gzip stream (RFC 1952) any `gzip -d` or browser reads.
  The deflate inside uses the fixed Huffman code and LZ77, so it packs less than `gzip` does (source text of
  400 KB: 105 KB against 88 KB). Data that does not shrink is stored, with a few bytes of overhead.
- `compress.gunzip(input: view String) -> Result<String, String>` reads any gzip stream of one member, up to
  64 MiB of output, and checks the CRC-32 and the length. Hostile input is an `Err`.

Both keep the whole input and output in memory; there is no streaming interface.

## Raw deflate (experimental)

- `compress.deflate(input: view String) -> String` makes a raw deflate stream (RFC 1951): what a ZIP entry holds.
- `compress.inflate(input: view String, limit: Int) -> Result<String, String>` reads one, and is an `Err` for more
  than `limit` bytes of output or for bytes after the stream.

## Run-length encoding

The wire format is a sequence of `(count, byte)` pairs, with
one byte per field. The encoder splits runs longer than 255 into consecutive
pairs. The empty input encodes as an empty output. The format has no framing
or checksum. It is not gzip.

- `compress.compress(input: view String) -> String` encodes the bytes of the
  input. Both input and output can contain arbitrary bytes, including NUL.
- `compress.decompress(input: view String) -> Result<String, String>` returns
  an error for odd-length inputs, counts of zero or decoded output greater
  than 16 MiB.

The exact wire format is covered by `tests/std_compress_format.yx` and the
decoding limit by `tests/std_compress_hostile.yx`.
