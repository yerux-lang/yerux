# sala

The full example: counter, to-dos, a validated sign-up form and a chat every visitor sees live. The session
secret comes from the environment.

```sh
yerux test
yerux run                                        # prints the first page
YARROW_SESSION_KEY=... yerux run src/main.yx -- serve 8000   # at least 32 private bytes
```

Open `/chat` in two browsers (or one private window) to see messages arrive.
