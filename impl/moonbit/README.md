# snlib-cli

Seongnam Library (성남시 도서관) CLI in MoonBit, compiled to Wasm and run
with moonx:

```bash
printf '%s\n' '{"keyword":"삼국지"}' |
  moonx ruseel/snlib-cli/cmd/snlib-cli@0.2.0 -- search-books
```

Commands take exactly one JSON object on stdin and return one JSON result.
See https://github.com/ruseel/snlib-cli for the skill, command reference,
and safety rules for login and request submission.
