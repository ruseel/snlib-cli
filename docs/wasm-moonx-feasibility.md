# Wasm / moonx feasibility (2026-12-22)

> Implemented later the same day: the boundaries were rewritten on core
> async APIs, CI/native releases were removed, and the launcher now runs
> the pinned mooncakes package with moonx. This document is kept as the
> record of the analysis that led there.

Question: can snlib-cli be compiled to Wasm and run with `moonx` instead of
shipping per-platform native binaries?

Verdict: **feasible, with a bounded rewrite of the three host boundaries.**
No pure-logic package needs to change its behavior. The work is replacing
libcurl + C stubs with MoonBit core async APIs, which makes the transport
(and therefore the call chain above it) `async`.

## Evidence

Toolchain: `moon 0.1.20261207` (official installer, re-run 2026-12-22).
Dependencies after update: `mizchi/crater-dom@0.19.3`,
`moonbitlang/x@0.5.10`.

1. Every package declares `supported_targets = "native"`, so
   `moon check --target wasm` / `--target wasm-gc` currently succeed
   vacuously ("no work to do"). In a scratch copy with those lines removed,
   both targets fail with exactly **4 errors**, all
   `extern "C" is unsupported in wasm(-gc) backend`:
   - `snlib/http_session/boundary.mbt` — `request_native` (libcurl)
   - `snlib/store/boundary.mbt` — `secure_write_native`, `file_mode_native`
   - `cmd/snlib-cli/main.mbt` — `getchar` (stdin)
   Nothing else blocks: model, html (crater-dom), remote, application and
   cli type-check for both Wasm targets unchanged. crater-dom and
   moonbitlang/x need no changes; `x/fs` already ships wasm/wasm-gc files.
2. With those 4 sites stubbed in the scratch copy, both targets build:
   `wasm` 724K, `wasm-gc` 474K (debug). The stubbed wasm binary runs under
   `moonrun` and answers `help` with the normal JSON envelope.
3. `moonx` only supports the linear-memory `wasm` target
   (`--target` possible values: `wasm`), and runs a `.mbtx` file or a
   published mooncakes package (`moonx user/module/package[@version]`).
   So the moonx route means publishing this module to mooncakes (or
   shipping a `.mbtx`), and users need MoonBit installed — unlike the
   current skill launcher, which needs only bash/curl/libcurl.
4. Host APIs exist in core, verified with a throwaway wasm program under
   `moonrun` (no policy file): `@async/stdio.stdin.read_all()`,
   `@env.args/get_env_var/now`, `@async/fs.write_binary(permission=0o600)`
   (file created mode 0600), and `@async/http.get` against a local server.
   - `moonbitlang/core/async/http` targets native/wasm/js (not wasm-gc,
     which matches moonx). It does **not** follow redirects (a 302 is
     returned as-is) and has **no cookie jar**; `Set-Cookie` is parsed
     into `ResponseHeader.cookies` (name/value/path/domain/secure/
     http_only/max_age/expires_raw).
   - External HTTPS could not be validated from the sandbox used for this
     check (direct sockets are intercepted; the proxy host does not
     resolve inside moonrun, and core http does not read `https_proxy`
     from the environment — a `Proxy` must be passed explicitly, unlike
     libcurl). TLS to snlib.go.kr must be re-checked on a normal network
     before committing to this route.

## What has to be written

- **HTTP session** (`http_session`): reimplement `exchange` on
  `@async/http`, preserving current libcurl semantics:
  cookie jar with domain/path/expiry/Secure rules and Netscape-format
  import/export compatibility with already-saved sessions, GET redirects
  (max 5, no HTTPS downgrade, no POST redirect), 10s connect / 30s total
  timeout, 8 MiB body cap (streaming read), gzip, form POST, header
  validation, and `https_proxy`/`no_proxy` handling if proxy support is
  to be kept. This is the bulk of the work and the main correctness risk:
  cookie/redirect edge cases are currently libcurl's problem.
- **Store** (`store`): `secure_write`/`file_mode` on `@async/fs`
  (`mkdir(permission=0o700)`, write temp with `permission=0o600`, fsync,
  `rename`), replacing `x/fs` + C stub. `file_mode_at` is only used by
  tests (asserting 0o600), so it can be dropped or reimplemented via
  `@async/fs` metadata if the bits are exposed.
- **Stdin** (`cmd`): `@async/stdio.stdin.read_all()` replaces `getchar`.
- **Async plumbing**: transport becomes
  `async (HttpRequest) -> HttpResponse raise TransportError`, so
  `remote`, `application`, `cli.run_with_transport` and `main`
  (`async fn main`) all become async. Mechanical, but it touches every
  layer and the tests that inject fake transports. Keeping the native
  libcurl transport behind the same async interface is possible, so one
  codebase can serve both native and wasm; `supported_targets` becomes
  `"native+wasm"` per package, with per-file `targets` options selecting
  the native vs wasm boundary implementations.
- **Distribution/CI**: publish to mooncakes for `moonx`, add a wasm
  check/build/test job, and decide the skill launcher story (moonx
  requires a MoonBit install; the native download path needs none).

## Risks / open questions

- TLS + real snlib.go.kr behavior under moonrun is unverified (see above).
- Cookie jar correctness (expiry parsing, domain matching) replaces a
  battle-tested libcurl engine; the existing python HTTP tests
  (28 tests) are the safety net and should run against the wasm binary.
- `moonrun --policy` sandboxing is experimental; without a policy the
  wasm program has ambient fs/net/env access, same as the native binary.
- Core async packages are the least stable part of MoonBit 1.0 RC;
  expect API churn there more than elsewhere.
