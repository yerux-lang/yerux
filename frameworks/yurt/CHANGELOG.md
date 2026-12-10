# Changelog

## Unreleased

- Polls offers a Linux SQLite backend and generic JSON list and detail routes. The SQLite test checks CSRF and persistence after reopening.
- Polls persists votes and admin edits when `POLLS_DATABASE` is set. Failed writes leave the previous snapshot visible.

## 0.1.0

- Initial standalone package with routing, forms, an admin, templates and versioned model tables.
