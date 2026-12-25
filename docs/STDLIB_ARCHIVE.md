# `std.archive`: tar and ZIP (experimental)

Reads and writes tar and ZIP archives held in memory. A `String` holds the bytes. It is experimental: names and
types may change.

```yerux
import std.archive

fn main() {
  var entries = List<archive.Entry>.new()
  entries.push(archive.directory("notes"))
  entries.push(archive.file("notes/today.txt", "water the plants\n"))
  let zip = archive.zip_write(entries).unwrap()
  for entry in archive.zip_read(zip).unwrap() {
    print("{entry.name} {entry.data.len()}")
  }
}
```

| Function | Result |
|---|---|
| `tar_write(entries)`, `zip_write(entries)` | `Result<String, String>` |
| `tar_read(data)`, `zip_read(data)` | `Result<List<Entry>, String>`, with `limits()` |
| `tar_read_with(data, limits)`, `zip_read_with(data, limits)` | the same with your limits |
| `file(name, data)`, `directory(name)` | an `Entry` (fields `name`, `is_dir`, `data`, `mode`, `mtime`) |
| `safe_name(name)` | whether a name stays inside the folder it is unpacked into |

Formats read: ustar with pax and GNU long names; ZIP with stored and deflated entries. Not supported: ZIP64,
encryption, archives in parts, other compression methods, owners and extended attributes. For `.tar.gz`, run the
bytes through `compress.gunzip` (at most 64 MiB of output) or `compress.gzip`.

## Hostile input

Reading returns an `Err`, and nothing else happens, for:

- a name that is absolute, has `..`, `.` or empty parts, a backslash, a NUL or a drive letter, or appears twice;
- symbolic and hard links, devices and FIFOs;
- more than 10000 entries, an entry over 64 MiB, over 256 MiB together, or a ZIP entry over 1 MiB that would
  inflate 200 times or more (`Limits` changes each);
- a ZIP entry that inflates to more than it declares, a wrong checksum, local and central headers that disagree
  on a name, or entries that share bytes.

The module does not unpack to disk. When you write the files yourself, keep in mind that a safe name can still go
through a symbolic link that already exists in the target folder: unpack into a new, empty folder. Names that
differ only in case are different entries here and the same file on some systems.

## Reading and writing files

`fs.read_to_string` accepts only UTF-8 text, so read an archive with `fs.read_bytes` and push each byte
(`out.push_byte(data[i].to_int())`); write it with `fs.write_bytes(path, fs.string_bytes(data)[0..data.len()])`.

ZIP stores times to two seconds, without a zone, from 1980: they are written and read as UTC, so an archive made
elsewhere in local time shows that local time.
