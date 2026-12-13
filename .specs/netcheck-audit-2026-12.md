# Repository Quality Audit (2026-12) and Must-Fix Remediation Spec

- **Version:** 0.3 (2026-12-13)
- **Status:** Must-fix wave (`AUD-01` to `AUD-11`) implemented on 11 separate branches off `chore/deps-2026-12` and merged together through `integrate/audit-must-fix` (PR #46). Review follow-ups closed: AUD-05 `VerifySVID` for spire checks (PR #47, design in §4); AUD-08 duplicate helper, AUD-11 reflection replaced by the SSO wrapper and manual note on `verified: false` (PR #48).
- **Scope:** Full repository audit (`AUD-01` to `AUD-20`); this spec covers the **Must fix** wave (`AUD-01` to `AUD-11`)
- **Branching:** One branch per finding, named `fix/<ID>-<slug>` (e.g. `fix/AUD-01-http-before-connect`), branched cleanly from `chore/deps-2026-12` (after updating Go 1.27.5, modules, and workflows)

## 1. Audit Summary & Finding Registry

Assumed load: CLI runs with up to hundreds of checks per bundle, plus long-running Go services embedding `pkg/netcheck` to run checks repeatedly with network limits or custom TLS options.

| ID | Priority | Summary | Location | Branch | Status |
| :-- | :-- | :-- | :-- | :-- | :-- |
| `AUD-01` | Must fix | Per-check `BeforeConnect` hook bypassed on HTTP/HTTPS (and unrejected on SSO) | `pkg/netcheck/http.go`, `pkg/netcheck/networks.go` | `fix/AUD-01-http-before-connect` | Implemented (`b4dbc42`) |
| `AUD-02` | Must fix | CLI logs raw bundle credentials on load or validation error | `cmd/netcheck/main.go` | `fix/AUD-02-cli-redact-log-path` | Implemented (`a27cec8`) |
| `AUD-03` | Must fix | Percent-encoded URL passwords leak into errors and logs | `pkg/netcheck/fetch/fetch.go`, `pkg/netcheck/run.go`, `pkg/netcheck/http.go` | `fix/AUD-03-scrub-encoded-credentials` | Implemented (`300b49e`) |
| `AUD-04` | Must fix | Cloned per-attempt `*http.Transport` leaks sockets and goroutines | `pkg/netcheck/http.go` | `fix/AUD-04-http-transport-leak` | Implemented (`7688ee7`) |
| `AUD-05` | Must fix | PostgreSQL drops run-level `AfterConnect`; SPIRE overwrites `VerifyCertificate` | `pkg/netcheck/postgres/postgres.go`, `pkg/netcheck/spire/spire.go`, `pkg/netcheck/hooks.go` | `fix/AUD-05-postgres-spire-hooks` | Implemented (`ecffce8`) |
| `AUD-06` | Must fix | JSON bundles with UTF-8 BOM fail to parse | `pkg/netcheck/fetch/fetch.go` | `fix/AUD-06-fetch-json-bom` | Implemented (`999a00f`) |
| `AUD-07` | Must fix | Context cancellation hangs until full check timeout on SSH and `AfterConnect` | `pkg/netcheck/ssh.go`, `pkg/netcheck/hooks.go` | `fix/AUD-07-ctx-cancel-ssh-afterconnect` | Implemented (`7dd65d4`) |
| `AUD-08` | Must fix | UDP check reports `Passed` when check timeout expires before `UDPGrace` | `pkg/netcheck/tcp.go` | `fix/AUD-08-udp-timeout-false-pass` | Implemented (`ed1abaa`) |
| `AUD-09` | Must fix | Windows CLI breaks `--template`, log env vars, and log file creation (`path` vs `filepath`) | `cmd/netcheck/print.go`, `cmd/netcheck/init.go`, `pkg/metadata/metadata.go` | `fix/AUD-09-windows-filepath` | Implemented (`43a5f4c`) |
| `AUD-10` | Must fix | Redis `Fetch` ignores `maxSize` and allocates full value in memory | `pkg/netcheck/fetch/redis/redis.go` | `fix/AUD-10-redis-maxsize` | Implemented (`bcbc7e8`) |
| `AUD-11` | Must fix | HTTPS reports `TLS.Verified = true` when custom or SSO client skips verification | `pkg/netcheck/http.go`, `pkg/netcheck/sso/sso.go` | `fix/AUD-11-https-tls-verified` | Implemented (`9af0f50`) |
| `AUD-12` | Should fix | `Run` and `RunCheck` apply `Limits` inconsistently; negative settings and zero retries mishandled | `pkg/netcheck/run.go`, `pkg/netcheck/validate.go` | `fix/AUD-12-limits-validation` | Deferred |
| `AUD-13` | Should fix | `netcheck version` exits `2` on bad flags instead of `1` | `internal/command/version/command.go` | `fix/AUD-13-version-exit-code` | Deferred |
| `AUD-14` | Should fix | Dead package `internal/logging` | `internal/logging/` | `fix/AUD-14-remove-dead-logging` | Deferred |
| `AUD-15` | Should fix | Redundant direct dependency `github.com/jedib0t/go-pretty/v6` | `internal/extensions/colour.go`, `go.mod` | `fix/AUD-15-drop-go-pretty` | Deferred |
| `AUD-16` | Should fix | `internal/spinner` ignores `WithSpeed`, deadlocks on double `Stop()`, panics on empty sequence, 15 unused constants | `internal/spinner/spinner.go` | `fix/AUD-16-spinner-bugs-cleanup` | Deferred |
| `AUD-17` | Should fix | ICMP DNS lookup ignores `ctx` when no network limits are set | `pkg/netcheck/icmp.go`, `pkg/netcheck/networks.go` | `fix/AUD-17-icmp-ctx-dns` | Deferred |
| `AUD-18` | Should fix | Text output corrupts non-ASCII names and omits PostgreSQL default port `5432` | `cmd/netcheck/print.go` | `fix/AUD-18-text-utf8-pg-port` | Deferred |
| `AUD-19` | Should fix | Missing regression tests for security and cancellation paths (covered per finding in `AUD-01`–`AUD-11`) | `pkg/netcheck/`, `cmd/netcheck/` | (covered by `AUD-01`–`AUD-11`) | Implemented |
| `AUD-20` | Nice to have | PowerShell completion stops matching `--format` choices after typing a prefix | `internal/command/completion/completion.go` | `fix/AUD-20-powershell-completion` | Deferred |

Lean opportunity (Should-fix wave): `-120 lines, -1 direct dependency` (`AUD-14`, `AUD-15`, `AUD-16`).

Not checked during the audit: `test/lab/` VM scripts and acceptance tests (require LXD/KVM); `docs/manual/` and `docs/build.sh` (require Docker/Podman); `-tags integration`, `-tags stress`, `make vuln`, and `make secrets` (require network/containers); most non-core `*_test.go` files were executed (`go test -race ./...`, all passed) rather than read line by line.

## 2. Detailed Audit Findings

### Must fix (`AUD-01` – `AUD-11`)

- **`AUD-01` — Per-check `BeforeConnect` hook bypassed on HTTP/HTTPS (`pkg/netcheck/http.go:L58-88`, `pkg/netcheck/networks.go:L16-18`)**
  - *Problem:* `cfg.limited()` checks only `cfg.allowed`, `cfg.denied`, and `cfg.hooks.BeforeConnect`. A check-level `Check.Hooks.BeforeConnect` leaves `cfg.limited() == false`, so `httpRunner.client` keeps `http.DefaultTransport` and never installs `cfg.dialer().DialContext`. On `SSO: true`, check-level `BeforeConnect` is neither rejected nor executed.
  - *Impact:* Per-check SSRF/egress vetoes fail open on HTTP and HTTPS.

- **`AUD-02` — CLI logs raw bundle credentials on error (`cmd/netcheck/main.go:L176-178`, `L197-199`)**
  - *Problem:* `fail("Cannot load the bundle", err, "path", arg)` and `fail("Invalid bundle", err, "path", arg)` pass raw CLI `arg` to `slog.Error`.
  - *Impact:* Passwords and Consul ACL tokens in bundle URLs leak verbatim into logs whenever `NETCHECK_LOG_LEVEL` is enabled.

- **`AUD-03` — Percent-encoded URL passwords leak into errors and logs (`pkg/netcheck/fetch/fetch.go:L188-194`, `pkg/netcheck/run.go:L248-257`)**
  - *Problem:* `fetch.scrub` searches `err.Error()` for the decoded `u.User.Password()` (e.g. `p@ss`), while `*url.Error` embeds the percent-encoded URL (`p%40ss`). Similarly, `run.go:scrub` checks only the raw `address[:i+1]` slice, missing cases where `net/http` re-encodes userinfo (e.g. `%2f` -> `%2F`).
  - *Impact:* Passwords with special characters (`@`, `:`, `/`, `%`, `#`) leak into errors, JSON/YAML reports, and logs.

- **`AUD-04` — Cloned per-attempt `*http.Transport` leaks sockets and goroutines (`pkg/netcheck/http.go:L27-42`, `L70-88`)**
  - *Problem:* When `Check.TLS != nil` or network limits/hooks apply, `httpRunner.client` clones `http.Transport` for a single attempt, leaves keep-alives enabled, and never calls `CloseIdleConnections()`. Against real keep-alive servers, each attempt orphans an open TCP socket and two goroutines (`readLoop`/`writeLoop`) for 90 seconds.
  - *Impact:* File descriptor and goroutine accumulation under large bundles or repeated library runs.

- **`AUD-05` — PostgreSQL drops run-level `AfterConnect`; SPIRE overwrites `VerifyCertificate` (`pkg/netcheck/postgres/postgres.go:L32-49`, `pkg/netcheck/spire/spire.go:L64-84`)**
  - *Problem:* `postgres.Runner` sets `c.Hooks.AfterConnect`, causing `effectiveHooks` to replace and drop any run-level `WithHooks(Hooks{AfterConnect: ...})`. `spire.Runner` unconditionally overwrites `h.VerifyCertificate`, discarding any check-level or run-level `VerifyCertificate` hook even though `Validate()` accepts it.
  - *Impact:* Security or protocol hooks configured by callers silently fail to run.

- **`AUD-06` — JSON bundles with UTF-8 BOM fail to parse (`pkg/netcheck/fetch/fetch.go:L143-176`)**
  - *Problem:* `Parse` strips `\xef\xbb\xbf` into `trimmed` to detect JSON, then passes untrimmed `data` to `json.Unmarshal`.
  - *Impact:* Valid JSON bundles saved with a UTF-8 BOM fail to load.

- **`AUD-07` — Context cancellation hangs on SSH and `AfterConnect` (`pkg/netcheck/ssh.go:L28-43`, `pkg/netcheck/hooks.go:L87-97`)**
  - *Problem:* `sshRunner.Run` and `afterConnect` set `conn.SetDeadline` from `ctx.Deadline()` only and never cancel the blocked socket when `ctx.Done()` fires.
  - *Impact:* Ctrl-C or caller cancellation blocks for up to the full check timeout (20s default, up to 5 minutes) against a silent TCP peer.

- **`AUD-08` — UDP check reports `Passed` on timeout before `UDPGrace` (`pkg/netcheck/tcp.go:L49-67`)**
  - *Problem:* When `ctx.Deadline()` is earlier than `UDPGrace` (200ms), `conn.Read` hits `ctx`'s deadline, `errorsAsTimeout` matches, and `udpRunner` returns `nil` (`Passed`).
  - *Impact:* Timed-out or cancelled UDP checks falsely report `passed`.

- **`AUD-09` — Windows CLI breaks `--template`, log env vars, and log file creation (`cmd/netcheck/print.go:L123`, `cmd/netcheck/init.go:L25,L85,L110,L123`, `pkg/metadata/metadata.go:L76,L100`)**
  - *Problem:* Uses POSIX `path.Base`/`path.Clean` instead of `filepath.Base`/`filepath.Clean`, and does not strip `.exe` in `envName`.
  - *Impact:* `--template=C:\dir\out.tpl` fails with an empty-template error and `NETCHECK_LOG_*` env vars do not match on Windows.

- **`AUD-10` — Redis `Fetch` ignores `maxSize` (`pkg/netcheck/fetch/redis/redis.go:L34-45`)**
  - *Problem:* `Fetch` ignores `maxSize` and runs `client.Get`, downloading and allocating the full Redis value (up to 512 MiB) before `fetch.Load` rejects it.
  - *Impact:* Untrusted or oversized Redis keys can OOM the process.

- **`AUD-11` — HTTPS reports `TLS.Verified = true` when custom or SSO client skips verification (`pkg/netcheck/http.go:L47-49`)**
  - *Problem:* `Verified` is computed solely from `c.TLS == nil || !c.TLS.InsecureSkipVerify`, ignoring `InsecureSkipVerify: true` on `WithHTTPClient` or `WithSSOClient`.
  - *Impact:* Unverified TLS connections are falsely reported as `verified: true`.

### Should fix (`AUD-12` – `AUD-19`) and Nice to have (`AUD-20`)

Tracked in the registry table above for follow-up branches after the Must-fix wave completes (`AUD-19` regression tests are implemented directly inside each Must-fix branch).

## 3. Threat Model (Must-Fix Wave)

| ID | Threat | Affected Findings | Mitigation |
| :-- | :-- | :-- | :-- |
| `T-A1` | SSRF / egress policy bypass when a caller relies on per-check `BeforeConnect` on HTTP/HTTPS or SSO | `AUD-01` | Treat per-check `BeforeConnect` identically to run-level limits in `httpRunner.client`: enforce custom dialer + disable proxy for non-SSO, refuse combination on SSO. |
| `T-A2` | Credential disclosure (HTTP passwords, Redis passwords, Consul ACL tokens) in logs, stderr, or JSON/YAML reports | `AUD-02`, `AUD-03` | Redact CLI bundle locations before `slog.Error`; scrub both raw, percent-encoded, normalized, and decoded forms of userinfo from all errors before returning or logging. |
| `T-A3` | Resource exhaustion (file descriptor / goroutine exhaustion or memory OOM) under load or hostile remote data | `AUD-04`, `AUD-10` | Never leave keep-alive connections open on discarded HTTP transports; cap Redis reads on the wire at `maxSize+1` bytes via `GETRANGE`. |
| `T-A4` | Silent security-hook drop on PostgreSQL or SPIRE checks | `AUD-05` | Preserve run-level `AfterConnect` on PostgreSQL; make `VerifyCertificate` behaviour on SPIRE explicit and non-silent (reject or chain — see §4). |
| `T-A5` | False trust / false pass in check evidence | `AUD-08`, `AUD-11` | Never report UDP `Passed` when `ctx.Err() != nil`; derive HTTPS `TLS.Verified` from the actual transport configuration (defaulting to `false` when opaque). |
| `T-A6` | Denial of shutdown / hung worker pool on tarpitted SSH, PostgreSQL, or UDP peers | `AUD-07`, `AUD-08` | Wire race-free `context.AfterFunc` deadline cancellation on all raw-socket operations (`ssh`, `afterConnect`, `udp`). |

## 4. Design & Implementation Plan (`AUD-01` – `AUD-11`)

Each finding gets its own branch `fix/AUD-XX-<slug>`, written TDD-first (AGENTS.md rule 4): write failing tests matching the acceptance criteria, implement the minimal fix, verify with `go test -race ./...` and `make lint`, check secrets/vulns, and commit cleanly.

### Decisions (the user, 2026-12-13)

| Question | Decision |
| :-- | :-- |
| Base branch & deps | Update Go toolchain (`1.27.5`), Go modules, and GitHub workflows to latest on `chore/deps-2026-12`, commit cleanly, and branch each `fix/AUD-XX-*` from it. |
| `AUD-04` (HTTP transport leak) | Set `t.DisableKeepAlives = true` on cloned one-shot transports (minimal, zero idle sockets/goroutines). |
| `AUD-05` (SPIRE `VerifyCertificate`) | Reject `Check.Hooks.VerifyCertificate` on `spire` checks in `Validate()` (`spire` verifies X509-SVIDs; extra checks belong in `AfterHandshake`). |
| Implementation scope | Approved to implement all 11 Must-fix branches (`AUD-01` through `AUD-11`), one branch per finding. |

### Per-Finding Branch Plans

#### `AUD-01` — `fix/AUD-01-http-before-connect`
- **Files:** `pkg/netcheck/networks.go`, `pkg/netcheck/http.go`, `pkg/netcheck/hooks_test.go`
- **Design:** Add `func (cfg *config) limitedFor(c Check) bool { return cfg.limited() || (c.Hooks != nil && c.Hooks.BeforeConnect != nil) }` in `networks.go` and call `h.cfg.limitedFor(c)` in `httpRunner.client(c)` (both the SSO check and the transport clone/dialer block).
- **Tests first:**
  - HTTP and HTTPS checks with check-level `BeforeConnect` veto (no run-level limits) fail with `ErrNetworkNotAllowed` and never reach the server.
  - HTTP check with `SSO: true` and check-level `BeforeConnect` fails with the SSO/limits error.

#### `AUD-02` — `fix/AUD-02-cli-redact-log-path`
- **Files:** `cmd/netcheck/sources.go`, `cmd/netcheck/main.go`, `cmd/netcheck/main_test.go`
- **Design:** Add `redactLocation(loc string) string` in `cmd/netcheck/sources.go`: return `loc` unchanged if it has no `"://"`; parse with `url.Parse` and return `u.Redacted()`; if parsing fails, return `"[invalid URL]"` so credentials in malformed URLs never leak. Use `redactLocation(arg)` in both `fail(..., "path", ...)` calls in `main.go`.
- **Tests first:** Capture `slog` output during CLI runs with failing HTTP, Consul ACL token, invalid-bundle, and malformed URLs containing secrets; assert the secret never appears in stdout, stderr, or `slog`.

#### `AUD-03` — `fix/AUD-03-scrub-encoded-credentials`
- **Files:** `pkg/netcheck/fetch/fetch.go`, `pkg/netcheck/fetch/fetch_test.go`, `pkg/netcheck/run.go`, `pkg/netcheck/http_test.go`
- **Design:**
  - In `fetch/fetch.go:scrub(err, u)`: when `u.User != nil`, replace `u.String()` with `u.Redacted()`, replace `u.User.String()+"@"` with `u.User.Username()+":***@"`, and replace decoded password `pw` (when non-empty) with `"***"`.
  - In `pkg/netcheck/run.go:scrub(err, address)`: strip both raw `address[:i+1]` and the `url.Parse`-normalized `u.User.String()+"@"` (and decoded password when present) so re-encoded `%2F` and decoded forms are always removed.
- **Tests first:** Failing `fetch.Load` and `netcheck.RunCheck` (HTTP) with `p%40ss`, `p%2fss`, and `a:b` encoded passwords; assert raw, decoded, and uppercase-re-encoded forms never appear in `err` or debug logs.
- **Fuzz proposal (AGENTS.md rule 9):** Add `FuzzScrub` in `pkg/netcheck/fetch/fetch_test.go` and `pkg/netcheck/bench_fuzz_test.go` ensuring a generated password never survives `scrub`.

#### `AUD-04` — `fix/AUD-04-http-transport-leak`
- **Files:** `pkg/netcheck/http.go`, `pkg/netcheck/http_test.go`
- **Design:** Per approved choice (Option A: `t.DisableKeepAlives = true` on cloned transports; or Option B: per-`Run` cached limited transport closed on `Run` exit + `DisableKeepAlives` for `c.TLS`).
- **Tests first:** Keep an `httptest.Server` and `httptest.NewTLSServer` open while running HTTP/HTTPS checks with `WithAllowedNetworks` and `Check.TLS`; assert the client leaves zero `persistConn` idle goroutines before the test server closes (and verify `goleak`).
- **Benchmark proposal (AGENTS.md rule 9):** Add `BenchmarkHTTPWithAllowedNetworks` in `pkg/netcheck/bench_fuzz_test.go`.

#### `AUD-05` — `fix/AUD-05-postgres-spire-hooks`
- **Files:** `pkg/netcheck/hooks.go`, `pkg/netcheck/postgres/postgres.go`, `pkg/netcheck/spire/spire.go`, `pkg/netcheck/hooks_test.go`, `pkg/netcheck/postgres/postgres_test.go`, `pkg/netcheck/spire/spire_test.go`, docs (`docs/manual/`)
- **Design:**
  - Export `EffectiveHooks(ctx context.Context, c Check) Hooks` in `pkg/netcheck/hooks.go` (preserving `TLSHandshake`'s v2 signature).
  - In `postgres.Runner`: resolve `own := netcheck.EffectiveHooks(ctx, c).AfterConnect` so `negotiate` runs first, then `own` (check-level or run-level).
  - In `spire`: apply approved Option A (reject `Check.Hooks.VerifyCertificate` in `validateHooks` for `SPIRE`, update `hooks.go` doc comment and manual) or Option B (chain `own := netcheck.EffectiveHooks(ctx, c).VerifyCertificate` after `x509svid.ParseAndVerify`).
- **Tests first:**
  - PostgreSQL check with run-level `WithHooks(Hooks{AfterConnect: ...})` runs both `SSLRequest` and the run-level hook (and fails if the run-level hook fails).
  - SPIRE check with `VerifyCertificate` behaves per chosen Option A (validation error) or Option B (both SVID verification and caller verifier run, and neither can weaken the other).

#### `AUD-05` follow-up — `fix/AUD-05-spire-verify-svid`

Review of the merged `AUD-05` found that a run-level `VerifyCertificate` (`WithHooks`) is still dropped without notice on `spire` checks: `spire.Runner` installs its own `VerifyCertificate`, which replaces the run's. Decision (the user, 2026-12-13): add a hook of its own for `spire` checks rather than overloading `VerifyCertificate`.

- **API:** a new field `Hooks.VerifySVID func(id string, chain []*x509.Certificate) error`. Plain types only: the core package may not import go-spiffe (`TestImportAllowList`).
- **Semantics:** called by the `spire` runner after `x509svid.ParseAndVerify` and the `spiffe_id` comparison succeed, with the verified SPIFFE ID and the chain, leaf first. It adds to the SVID verification and never replaces it; an error fails the check. The check's hook replaces the run's, as for `AfterConnect`, `VerifyCertificate` and `AfterHandshake`. A panic fails the check with `VerifySVID hook panic`.
- **Facts:** `verified` and `verifier` stay as they are today for `spire` checks: the SVID verification decides, the hook can only refuse.
- **Validation:** `Validate` rejects `VerifySVID` on every protocol but `spire`; `VerifyCertificate` stays rejected on `spire`.
- **Run-level `VerifyCertificate` on `spire`:** stays not applied, and the documentation says so (`hooks.go`, manual chapter 15) and points to `VerifySVID`, so the behaviour is no longer silent.
- **Tests first:** run-level and check-level `VerifySVID` run with the verified ID; the check's replaces the run's; an error and a panic fail the check; the hook is not called when SVID verification fails; `Validate` accepts it on `spire` and rejects it on `tls` and `tcp`; `EffectiveHooks` merges it.
- **Threat model:** closes the remaining part of `T-A4` (no security hook is dropped in silence on `spire`).

#### `AUD-06` — `fix/AUD-06-fetch-json-bom`
- **Files:** `pkg/netcheck/fetch/fetch.go`, `pkg/netcheck/fetch/fetch_test.go`
- **Design:** Strip UTF-8 BOM via `data = bytes.TrimPrefix(data, []byte{0xef, 0xbb, 0xbf})` before trimming whitespace into `trimmed`, so `json.Unmarshal(data, &b)` and `yaml.Unmarshal(data, &b)` both receive BOM-free bytes.
- **Tests first:** `Parse` with `\xef\xbb\xbf` + JSON (`Unknown` and `JSON` hints) and `\xef\xbb\xbf` + YAML passes; add BOM JSON seed to `FuzzParse`.

#### `AUD-07` — `fix/AUD-07-ctx-cancel-ssh-afterconnect`
- **Files:** `pkg/netcheck/ssh.go`, `pkg/netcheck/hooks.go`, `pkg/netcheck/ssh_udp_icmp_test.go`, `pkg/netcheck/hooks_test.go`, `pkg/netcheck/postgres/postgres_test.go`
- **Design:** Add a small shared helper `interruptOnCancel(ctx context.Context, conn net.Conn) (cleanup func())` using `context.AfterFunc` + a `done` channel so calling `cleanup()` guarantees the `SetDeadline(time.Now())` goroutine has finished before any subsequent socket call or deadline reset (100% race-free under `-race`). Use it in `sshRunner.Run` and `afterConnect`.
- **Tests first:** Against a silent TCP peer with `Timeout: 10s`, cancel `ctx` after 50ms for SSH, TCP `AfterConnect`, and PostgreSQL; assert `RunCheck` returns `Skipped` / `context.Canceled` within `< 1s` and passes `goleak`.

#### `AUD-08` — `fix/AUD-08-udp-timeout-false-pass`
- **Files:** `pkg/netcheck/tcp.go`, `pkg/netcheck/ssh_udp_icmp_test.go`
- **Design:** In `udpRunner.Run`, wire `interruptOnCancel(ctx, conn)` (from `AUD-07`, or local helper if branched independently from `main`), and in the `errorsAsTimeout(err, &ne)` branch return `detail, ctx.Err()` whenever `ctx.Err() != nil`.
- *Review follow-up (`fix/audit-followups-08-11`):* the merged branch carried its own copy of the helper; `udpRunner.Run` now calls `interruptOnCancel`.
- **Tests first:**
  - Silent open UDP socket with `Timeout: 30ms` and `UDPGrace: 200ms` fails with `context.DeadlineExceeded`.
  - Silent open UDP socket with `Timeout: 5s` and `UDPGrace: 2s` cancelled after 50ms returns `Skipped` / `context.Canceled` promptly.

#### `AUD-09` — `fix/AUD-09-windows-filepath`
- **Files:** `cmd/netcheck/print.go`, `cmd/netcheck/init.go`, `pkg/metadata/metadata.go`, `cmd/netcheck/init_test.go`, `cmd/netcheck/print_test.go`
- **Design:** Replace `path.Base`/`path.Clean` with `filepath.Base`/`filepath.Clean` in `cmd/netcheck/print.go`, `cmd/netcheck/init.go`, and `pkg/metadata/metadata.go`. In `cmd/netcheck/init.go`, add helper `binaryName(arg0 string) string` (using `filepath.Base`, stripping `.exe` suffix case-insensitively for `envName`).
- **Tests first:** Unit tests for `envName` with `.exe` suffix and paths, `writeTemplate` with nested path, plus `GOOS=windows go build ./cmd/netcheck` verification.

#### `AUD-10` — `fix/AUD-10-redis-maxsize`
- **Files:** `pkg/netcheck/fetch/redis/redis.go`, `pkg/netcheck/fetch/redis/fake_test.go`, `pkg/netcheck/fetch/redis/redis_test.go`
- **Design:** In `redis.source.Fetch(ctx, u, maxSize)`: when `maxSize > 0`, fetch with `client.GetRange(ctx, key, 0, maxSize).Result()` (reads at most `maxSize+1` bytes on the wire with no TOCTOU race). When the returned string is empty, call `client.Exists(ctx, key).Result()` and return a missing-key error (`goredis.Nil`) if `0`. Update `fakeRedis` to support `GETRANGE` and `EXISTS`.
- **Tests first:** Oversize Redis key fails with `fetch.Load`'s size error while the fake Redis server confirms `GET` was never issued (only `GETRANGE` up to `maxSize`); missing key still returns a missing-key error; valid key under limit passes.
- **Lab/integration note (AGENTS.md rule 10):** Verify against real Redis via `go test -tags integration ./pkg/netcheck/fetch/redis` and the lab Redis server before release.

#### `AUD-11` — `fix/AUD-11-https-tls-verified`
- **Files:** `pkg/netcheck/http.go`, `pkg/netcheck/sso/sso.go`, `pkg/netcheck/http_test.go`, `pkg/netcheck/sso/sso_test.go`
- **Design:** Add helper `tlsVerified(c Check, client *http.Client) bool` in `pkg/netcheck/http.go`:
  - If `c.TLS != nil`, return `!c.TLS.InsecureSkipVerify`.
  - Inspect `client.Transport`: if `nil`, return `true` (`http.DefaultTransport` verifies); if `*http.Transport`, return `t.TLSClientConfig == nil || !t.TLSClientConfig.InsecureSkipVerify`; if it implements `interface{ TLSClientConfig() *tls.Config }`, inspect that config; otherwise return `false` (unknown transport cannot prove verification).
  - In `pkg/netcheck/sso/sso.go`, wrap `*spnego.Transport` in a thin unexported struct exposing `TLSClientConfig() *tls.Config` (zero new dependencies; keeps `TestImportAllowList` clean).
  - *Review follow-up (`fix/audit-followups-08-11`):* the first implementation read the field by reflection instead; replaced by the wrapper above (`sso.transport`), and the reflection branch removed from `transportTLSConfig`. **Maintenance:** whenever `go-spnego` is updated, check that `spnego.Transport` still embeds `http.Transport` and that its `TLSClientConfig` field is still the configuration its requests use (note on `sso.transport`; `TestClientExposesItsTLSConfig` guards the wiring).
- **Tests first:**
  - `WithHTTPClient` whose `*http.Transport` has `InsecureSkipVerify: true` and `c.TLS == nil` reports `Detail.TLS.Verified == false`.
  - `WithSSOClient(sso.Client(sso.WithTLSConfig(&tls.Config{InsecureSkipVerify: true})))` against an `httptest.NewTLSServer` reports `Detail.TLS.Verified == false` (and `true` when verified with a trusted `RootCAs`).

## 5. Verification & Commit Checklist (AGENTS.md Rules 4–7, 11, 13)

For **every** branch `fix/AUD-XX-<slug>`:
1. Failing test written first; turns green after the minimal fix.
2. `go test -race ./...` passes (zero leaks under `goleak`).
3. `make lint` (`gofmt`, `go vet`, `golangci-lint`) passes.
4. Secret scan and `govulncheck` checked before commit (noting any offline sandbox limitation clearly).
5. Docs/comments updated where behaviour or contracts change (especially `AUD-05` in `docs/manual/` and `pkg/netcheck/hooks.go`).
6. Commit message references the finding ID (e.g. `fix(http): enforce per-check BeforeConnect hook (AUD-01)`).
7. Compliance check against this spec and its threat model (`T-A1`–`T-A6`).

## 6. Out of Scope for This Wave

- `AUD-12` through `AUD-18` and `AUD-20` (Should-fix and Nice-to-have findings) — tracked in §1 for a follow-up wave once `AUD-01`–`AUD-11` are merged.
- Overnight soak / lab rebuild runs (AGENTS.md rule 14): once `AUD-01`–`AUD-11` are merged into `main`, propose a follow-up overnight soak (`make soak`, ~8h) and `make lab-test` to validate `AUD-04`, `AUD-07`, `AUD-10`, and `AUD-11` against real servers.
