# Changelog

## Unreleased

- Licensed under the MIT License.

## 0.1.0

First version. Works inside one application; nothing here talks to another.

- `ErasureEngine::Manifest`: per table, whether a person's rows are erased,
  scrubbed, kept for a stated reason, or not personal. `check!` refuses a
  database with an unclassified table, an unreviewed personal looking column
  or an undeclared kind of stored file.
- `ErasureRequest`: waiting, locked, erased or cancelled, with a date before
  which nothing happens and a hold.
- `ErasureEngine::Eraser`: carries a request out in bounded batches, can be
  run again at any point, and says erased only after checking.
- `ErasureReceipt`: append-only, counts and fixed codes only.
