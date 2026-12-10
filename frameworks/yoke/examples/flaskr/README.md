# Flaskr blog

Run `yerux run` for an in-process tutorial, or `yerux test src` for authorization, CSRF and upload checks.
Run `yerux run src/main.yx -- --help` for the CLI. To serve it, set `YOKE_SECRET_KEY` to a private random
secret of at least 32 bytes and run `yerux run src/main.yx -- serve 5000`. Open http://127.0.0.1:5000,
register, log in and write a post. `GET /api/posts` lists posts as JSON. The New Post page can also submit
an authenticated UTF-8 text draft to `POST /upload`. Accounts and posts reset on restart.

Set `YOKE_UPLOAD_DIR` to an existing private directory outside the static tree to enable binary
attachments. A signed-in user can submit the attachment form on `/create` or send multipart
`POST /attachments` with `attachment` and `csrf_token` fields. A successful request returns 201
with a JSON identifier and byte count. Each attachment is limited to 256 KiB and stored as
received under a generated name, independent of the client filename. The app does not serve
attachments back to clients.

The server reads the standard `YOKE_*` options described in the package README. Flaskr keeps CSRF
enabled. Run `yerux run src/main.yx -- check-config` to validate settings before serving.
