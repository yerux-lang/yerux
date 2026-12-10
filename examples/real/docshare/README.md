# docshare: a document store behind a JSON API

Bearer tokens, one list per user, pages, `multipart/form-data` uploads, downloads and static files. Everything is in
memory: stopping the server forgets the documents.

```bash
yerux run examples/real/docshare/main.yx                # a scripted tour, no socket
yerux test examples/real/docshare/tests.yx

DOCSHARE_KEY=$(head -c 32 /dev/urandom | base64) DOCSHARE_PASSWORD=change-me-please \
  yerux run examples/real/docshare/main.yx serve 8080 ./public
curl -s -d '{"user":"ada","password":"change-me-please"}' http://127.0.0.1:8080/api/login
curl -s -H "Authorization: Bearer $TOKEN" -F title=Report -F file=@report.pdf http://127.0.0.1:8080/api/documents
```

It is a demo: one shared password, no rate limit and no TLS. The multipart parser and the static files are the app's
own (`multipart.yx`, `assets.yx`) because the standard library has neither (see `docs/FRICTION.md`, 351).
