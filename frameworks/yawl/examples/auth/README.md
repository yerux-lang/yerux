# Authenticated report API

Run `yerux run` for an in-process tour and `yerux test src` for JWT, typed REST parameters, compression, CORS,
rate limits, SSE and shutdown. To listen on loopback, set `JWT_SECRET` and `CLIENT_SECRET` to two private
random secrets of at least 32 bytes and run `yerux run src/main.yx -- serve 3000`.

| Request | Result |
| --- | --- |
| `POST /authorize` with JSON containing `client_id: "foo"` and `client_secret` | Returns an HS256 bearer token. |
| `GET /protected` with `Authorization: Bearer <token>` | Shows the authenticated subject. |
| `GET /report/8` with the same bearer token | Returns a JSON report. Add `Accept-Encoding: gzip` to request compression. |
| `GET /events` with the same bearer token | Returns two SSE messages and closes the stream. |
| `POST /shutdown` with the same bearer token | Returns 204, stops accepting and drains the active workers. |

The fixed window allows 120 requests per minute across the process. This is a loopback deployment
example with one configured client. The streaming callback checks the token and shares the buffered middleware’s request quota and the server emits a finite stream.
