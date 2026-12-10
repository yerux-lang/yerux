# Flaskr blog

Run `yerux run` for an in-process tutorial, or `yerux test src` for authorization, CSRF and upload checks.
Run `yerux run src/main.yx -- --help` for the CLI. To serve it, set `YOKE_SECRET_KEY` to a private random
secret of at least 32 bytes and run `yerux run src/main.yx -- serve 5000`. Open http://127.0.0.1:5000,
register, log in and write a post. `GET /api/posts` lists posts as JSON. The New Post page can also submit
an authenticated UTF-8 text draft to `POST /upload`. Accounts and posts reset on restart.
