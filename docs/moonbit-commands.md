# MoonBit commands

The CLI executes all advertised commands. Input is exactly one JSON object
on stdin; output is one JSON envelope with `outcome`, `code`, `message`, and
typed `data`. Field names use snake_case. Inspect the envelope: command failures
currently do not set a nonzero process exit code.

The CLI is a MoonBit Wasm package run with moonx:
`moonx ruseel/snlib-cli/cmd/snlib-cli@0.3.1 -- <command>`. The published
`impl/skills/snlib-cli/scripts/snlib-cli.sh` launcher runs the pinned
coordinate from `references/moonx-package.txt`; it requires Bash and MoonBit.

For source development, run `moon -C impl/moonbit update` once for a fresh
registry, then build with `moon -C impl/moonbit build --target wasm` and run
`moonrun impl/moonbit/_build/wasm/debug/build/cmd/snlib-cli/snlib-cli.wasm <command>`.
The same code also builds natively (`--target native`). Publishing a new
version is `moon -C impl/moonbit publish` (mooncakes) plus
`scripts/clawhub-release.bb publish --version VERSION` for the skill.

## Authentication and discovery

- `login`: `{"user_id":"YOUR_ID","password":"YOUR_PASSWORD"}`. Feed credentials
  from a private file (0600), not arguments or shell history. Login is confirmed
  with an independent account-page request. Passwords are not saved.
  Login uses the library ID login form (`loginType=id` on
  `www.snlib.go.kr`), not the government Any-ID (OIDC) flow that the
  plain login page now redirects through.
- `search-books`: `{"keyword":"키워드"}`. Optional `manage_codes` (array),
  `page`, `per_page`, `sort`, and `order`. Pagination must be positive.
  Public search does not inherit account cookies. Each result item
  includes `registration_number` and `call_number` (청구기호, the shelf
  call number; empty when the result page does not show one).

## Account queries

All require a cookie-bearing session:

| Command | Input | Result data |
| --- | --- | --- |
| `my-info` | `{}` | Patron/account fields |
| `loan-status` | `{"include_history":false}` | `loans`, `count`; excludes returned items by default |
| `loan-history` | `{}` | `loans`, `count` |
| `reservation-status` | `{}` | `reservations`, `count` |
| `interloan-status` | `{}` | `requests`, `count` |
| `hope-book-list` | `{}` | `items`, `count`; each item includes `rec_key` |
| `hope-book-detail` | `{"rec_key":"12345"}` | Applicant/book/request fields; missing optional fields are null |
| `basket-list` | `{}` or `{"group_key":"99999"}` | Group metadata, `books`, `count` |

`rec_key` and `group_key` are nonempty numeric strings, not JSON numbers.
List totals reflect the server's total when supplied; commands return the
current page, not an automatic fetch of every page. Loan status returns the
number of items after optional returned-item filtering.

## Write commands: prepare, confirm, submit

**Omitting `submit` or setting it to false performs preparation only.**
It fetches defaults but does not POST a library request. Result data includes
`prepared_payload`, `submit_attempted:false`, and `result_message:null`.

Before submission, obtain explicit confirmation of the book, receiving library,
and any personal/contact/consent fields. Then invoke the same command/input with
`"submit":true`. Do not automatically retry submissions after a network or
persistence error: the server may already have accepted the request. Check
`interloan-status` or `hope-book-list` first.

### Interloan

```json
{"manage_code":"MG","reg_no":"BOOK_REGISTRATION","apl_lib_code":"141484","submit":false}
```

`interlibrary-loan-request` is an alias. Required fields: two-letter
`manage_code`, nonblank `reg_no`, and six-digit `apl_lib_code`.
`give_lib_code` and `user_key` default to the preparation form.
`appendix_apply_yn` defaults to `"N"` and accepts `"Y"` or `"N"`.
Preparation verifies that the returned form is for the requested book.

### Hope book

```json
{
  "manage_code": "MU",
  "submit": false,
  "request": {
    "title": "도서명",
    "author": "저자",
    "publisher": "출판사",
    "publishYear": "2026",
    "eaIsbn": "9781234567890",
    "price": "30000",
    "email": "reader@example.invalid",
    "handPhone": "010-1234-5678",
    "smsReceiptYn": "Y"
  }
}
```

An empty request can inspect form defaults. Submission requires title, author,
publisher, valid manage code, contact email, valid phone, and explicit
`smsReceiptYn:"Y"` consent. Price, if supplied, must be digits.
The command extracts only the hope-book form, preserves hidden defaults,
respects checked controls, and handles textarea/select values.
Snake/hyphen aliases such as `publish_year`, `hand_phone`, and
`sms_receipt_yn` are accepted inside `request`.
An explicit phone replaces all three component fields; it is never silently
replaced by saved defaults when invalid.

Successful POSTs require explicit command-specific success evidence. Unknown
HTTP 200 responses or rejection messages yield `submit-failed`.
POST redirects are never followed and POST requests are never automatically
retried. Fixed submit paths prevent page-controlled actions from redirecting
personal information to another server.

## Session and error behavior

Sessions are stored as owner-only, atomically replaced JSON under
`$XDG_CONFIG_HOME/snlib-cli` (fallback `~/.config/snlib-cli`).
Cookies are bound to `SNLIB_BASE_URL`; changing the origin requires new login.
All account queries and request commands detect rejected sessions, invalidate
them, and persist refreshed cookies after completed operations without extending
the original three-hour TTL. Future login timestamps are rejected.
Legacy Clojure EDN sessions are left untouched and cannot authenticate the
CLI; log in once with this CLI.

- Missing/expired session: `session-missing` / `session-expired`.
- Wrong server: `session-origin-mismatch`.
- Remote authentication rejection: `login-rejected` / `session-rejected`.
- Invalid input: `invalid-command-input` (or JSON parsing codes).
- Network/TLS/size-limit failure: `http-request-failed`.
- HTTP/parse failure: `<command>-request-failed` / `<command>-response-parse-failed`.
- Failed confirmation: `<command>-submit-failed`.
- Persistence failure: `session-save-failed`.

Network timeout (30s), TLS verification, redirect limits (GET only, max 5,
no HTTPS downgrade), the 8 MiB body limit, cookie jar rules and
`https_proxy`/`http_proxy`/`no_proxy` handling are implemented in
`snlib/http_session` on top of `moonbitlang/core/async/http`. No live account was used during
implementation; fixtures and local HTTP tests cannot establish compatibility
with future website changes.

## Offline validation

```bash
moon -C impl/moonbit check --target wasm
moon -C impl/moonbit test --target wasm
moon -C impl/moonbit test --target native
moon -C impl/moonbit build --target wasm
python3 test/moonbit-wasm-cli/test-moonbit-http.py
python3 test/moonbit-wasm-cli/test-moonbit-commands.py
python3 test/moonbit-wasm-cli/test-moonbit-regressions.py
python3 test/skill-sh-test/test-skill-launcher.py
python3 test/skill-sh-test/test-release.py
```
