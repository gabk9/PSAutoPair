# Changelog

## 1.1.0

- Paste detection now uses three layers: `[Console]::KeyAvailable`, PSReadLine's internal key queue and a clipboard prefix match.
- Enter inserts a line break at the cursor while a paste is in progress, instead of executing the partial text.
- Quote handler skips the full-buffer scan while pasting (much faster on large pastes).
- Optional debug log through `$env:PSAUTOPAIR_DEBUG`.

## 1.0.0

- Initial release: auto-pairing of `()`, `[]`, `{}`, `""` and `''`, closing-character skip, smart Backspace.
- Bracket-balance aware skipping/pairing and context-aware quotes.
- Surround selection with brackets or quotes.
- Previous key bindings are restored on `Remove-Module`.
