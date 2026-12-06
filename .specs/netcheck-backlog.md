# netcheck: backlog

Work agreed for later, with what is known so far. An item here is not a specification: each needs its own, approved, before any code (AGENTS.md rule 1). Update this file when an item is added, started or done.

| No. | Item | Recorded | Status |
| :-- | :-- | :-- | :-- |
| 1 | A man page and shell completions (bash, zsh, fish, PowerShell), before v2.0.0 | 2026-11-18 | Done in v2.0.0 (PR #34): `.specs/netcheck-cli-extras.md` |
| 2 | One clean overnight soak (6 h) before the v2.0.0 tag | 2026-11-18 | Done: the 6 h run's only failures were the lab's DTLS server (F-4), fixed; `lab.sh dtls-stress` passes 150 cycles and 6,000 rounds (`.specs/netcheck-lab.md` §6) |
| 3 | `ligo` depends on netcheck pinned to a commit; bump to v2.0.0 after the release | 2026-11-18 | Done: `ligo` requires v2.0.0 since 2026-11-18 (`ligo` PR #62) |
| 4 | Environment variables in bundle locations, so that credentials need not be written in a URL | 2026-11-18 | Not started; see §4 |
| 5 | DTLS 1.3 | 2026-11-18 | Not started; waits for a library that speaks it; see §5 |
| 6 | A daemon mode: `netcheck serve` runs the bundles every so often, as a systemd unit, with signals and a configuration reload | 2026-11-18 | Not started; see §6 |
| 7 | Hooks into the check, and the `postgresql` and `spire` checks (v2.1.0) | 2026-11-19 | Built on `feature/tls-kinds`, release v2.1.0 after the merge: `.specs/netcheck-tls-kinds.md` |
| 8 | Per-check `allow_nets` and `deny_nets` in a bundle file; they narrow, never widen, the command line's | 2026-11-19 | Not started |
| 9 | Hook `AfterVerifyCertificate`: extra rules on top of the default verification (pinning, a margin before expiry) | 2026-11-19 | Not started; see §7 |
| 10 | Hook `AfterResponse` for http and https: an expected status or body | 2026-11-19 | Not started; see §7 |
| 11 | Hook for the SSH host key: verify it against an expected one | 2026-11-19 | Not started; see §7 |
| 12 | Hook `AfterAttempt(Result)` for metrics, with the daemon mode | 2026-11-19 | Not started; with item 6; see §7 |
| 13 | The Workload API socket as a trust source of the command (`--spiffe-socket`) | 2026-11-19 | Not started; it links gRPC into the command; see §7 |
| 14 | `sslmode` variants of `postgresql` (`require`, `verify-ca`), and a login check | 2026-11-19 | Not started; see §7 |
| 15 | A PostgreSQL with TLS and a SPIRE server in the netcheck lab | 2026-11-19 | Not started; ligo's lab covers both for now; see §7 |
| 16 | An expected outcome per check, `expect: open` or `expect: close`, so that a bundle can prove that a flow is blocked | 2026-12-06 | Not started; wanted soon (devstack-mcp-server drops its wrapper script for it); see §8 |

## 4. Environment variables in bundle locations

**Why.** A bundle kept on a server often needs credentials in its location: the user information of an `https://` URL (`https://[USER[:PASSWORD]@]HOST/PATH`), or the same part of a `redis://` or `consulkv://` one. Written on the command line they show in the process list and the shell history. The wish is to write `${MY_USERNAME}` and `${MY_PASSWORD}` where the user name and the password go, and have the command read the two values from its environment, so that the unit file, the script or the defaults file holds names and the secrets live in an environment file or a secret store.

**What makes it hard.**

- A value is data, not syntax. Put into a URL as it is, a password with `@`, `:`, `/`, `?` or `#` changes what the URL means, and a value of `evil.example@` in the user name could change the host. The expansion has to happen after the URL is parsed, by component, with each value escaped for the place it lands in (user name, password, path segment, query value).
- The expanded location is a secret. The report, the diagnostics, the logs and the error messages must show the location as it was written, with the variable names, as they scrub the password of a location today.
- An unset variable is an error that names the variable, never an empty string; a variable in the host part needs a decision (allowed, and the network limits apply to the result as they do now, or refused).
- One syntax, `${NAME}`, with a way to write a literal `$`; no `$NAME`, no default values, no command substitution, nothing a shell would do.

**Questions for the spec.** Which places expand: the locations on the command line only, or also the ones in the defaults file and, later, the daemon's configuration; whether the `.env` file that `NETCHECK_DOTENV` loads is a source of the variables; whether the same applies to the addresses of the checks (probably not: a bundle is data that may come from elsewhere, and it must not read the caller's environment).

## 5. DTLS 1.3

**Why.** The `dtls` check speaks DTLS 1.2 only. DTLS 1.3 (RFC 9147) is the current version, and a server that has dropped 1.2 cannot be checked.

**What makes it hard.** The `dtls` runner is built on `pion/dtls` v3, which implements 1.2 and no later version, and the standard library has no DTLS. The work waits for a library that speaks 1.3, or for the decision to write one, which is out of proportion for this tool. The lab's server (`test/lab/dtlsd`) is also built on pion, so a 1.3 server for the lab is a second thing to find.

**Direction.** Check where pion's 1.3 work stands, and what other libraries exist, when the item is taken up. The check should negotiate the highest version both sides speak, report it in `Detail.TLS.Version` (it says "DTLS 1.2" today), and keep working against 1.2-only servers; a bundle may need a way to pin the version, as the `tls` check's options do for TLS. The core package must keep not importing the DTLS runner.

## 6. A daemon mode

**Why.** Today `netcheck` runs the bundles once and exits, and cron or a timer repeats it. A host that is checked all day is better served by a long-lived process: it can run each bundle every X seconds, keep the last result, and be controlled like any service.

**Direction (to be confirmed in the spec).**

- A process command, `netcheck serve` (the AGENTS.md convention for the commands that run a process), that runs the bundles at an interval, set for all of them or for each one. It runs in the foreground, as a systemd unit expects (`Type=notify` or `simple`); it does not fork and detach itself, which a unit does not need and which makes signals and logs harder. The package installs a `netcheck.service`, with `AmbientCapabilities=CAP_NET_RAW` for the ICMP check and the usual hardening, and an `EnvironmentFile=` for the credentials of item 4.
- Signals: `SIGHUP` reloads the configuration (the bundles, the interval, the defaults file), and a configuration that does not load keeps the running one and says why; `SIGTERM` and `SIGINT` stop after cancelling the run in progress, as Ctrl-C does now, reporting the checks not finished as skipped; perhaps `SIGUSR1` to run the bundles now. With systemd, `sd_notify` for `READY`, `RELOADING` and `STOPPING`, and the watchdog.
- A run that is still going when the next is due is not overlapped: it is skipped and logged.

**Open questions.** Where the results go: the journal as structured log lines, a file in the formats and templates of today, an HTTP endpoint with the last report or Prometheus metrics, a webhook on a change of state; what the exit status of a stopped daemon means; how the daemon's own configuration is written (a file beside `netcheck.conf`), and whether a reload may add or remove bundles; how the memory and descriptors of a process that runs for weeks are judged (the soak already does that for the library).

**Threat model to write.** The reload path (a bad or hostile configuration file, a partial write), the privilege of the unit (an unprivileged user with only the ICMP capability), the exposure of the results if an endpoint is added, and the credentials in the unit's environment.

**Lab.** A scenario with the installed unit: `systemctl reload` and `kill -HUP`, a bad configuration during a reload, `systemctl stop` during a run, and a soak of the daemon against the faults of the lab.

## 7. Left out of v2.1.0

Decided in the spec of the hooks and the `postgresql` and `spire` checks (`.specs/netcheck-tls-kinds.md` §7). Each is one more field or flag on what v2.1.0 has, and none changes it.

- **Per-check networks (item 8).** `allow_nets` and `deny_nets` in a bundle file. The rule is fixed: a check can only narrow what the command line allows (deny is the union, allow the intersection), because a bundle fetched from a remote place must never widen `--deny-net`. Needs a spec and a threat-model row.
- **`AfterVerifyCertificate` (item 9).** `VerifyCertificate` replaces the default verification. Extra rules on top of it, such as a pin or a minimum time to expiry, today have to be written by redoing the default verification inside the hook, or as an `AfterHandshake` check on the verified chain.
- **`AfterResponse` (item 10).** An http or https check passes on a status from 200 to 399. A hook that sees the response (status, headers, the first bytes of the body) lets a program expect more. Needs a decision on how much body it may read (the 64 KiB cap stays).
- **SSH host key (item 11).** The `ssh` check does not verify the host key; it reports the fingerprint. A hook, or a field `ssh_host_key`, would make it a check of identity.
- **`AfterAttempt` (item 12).** Called with every attempt's result, so that the daemon of item 6 can feed Prometheus or a log without wrapping every runner.
- **`--spiffe-socket` (item 13).** The command takes a trust bundle file only. The Workload API source (`workloadapi.NewBundleSource`) needs gRPC and protobuf, which the command does not link today; programs that have it give it through `spire.WithSource`. To decide: link it into the command, or build a second binary.
- **`postgresql` beyond the handshake (item 14).** Only `verify-full` is checked. `sslmode=require` (encryption without verification) and `verify-ca` are `TLSOptions` the library already has; the command has no way to set them, and a check that logs in and runs `SELECT 1` would need a credential, which T-V3 rules out for now.
- **The lab (item 15).** `nc-servers` has no PostgreSQL with TLS and no SPIRE server; the two checks are tested with fakes and, for real, by ligo's lab through `flowcheck`.

## 8. An expected outcome per check

**Why.** A check that must fail is how a firewall, a security group or a network policy is proved: the flow the layout does not allow must not work. netcheck has no notion of it: a bundle passes only when every check connects, and exits 2 otherwise. A user who wants to prove "web reaches the application on 9000 and the database does not" needs two bundles and a script that inverts the verdict of the second. devstack-mcp-server (`test/lab/netcheck/check-flows.sh`, a shell script over `--format=json` and `jq`) is the first one to need it, and wants to drop the script.

**Direction (to be confirmed in the spec).** One more key in each check of a bundle file:

```yaml
checks:
  - address: 10.0.0.5:9000
    protocol: tcp
    expect: open      # the default: the check passes when the target answers
  - address: 10.0.0.6:5432
    protocol: tcp
    expect: close     # the check passes when the target does not answer
```

`open` is the default and is the value 0 of the field, `close` is 1, so that a bundle that does not set it, and the zero value of the library's field, keep today's behaviour. In the report, the exit status and the JSON the verdict of a check is its outcome compared with what was expected, and the report says which it was (`expect` and the outcome as seen), so that a reader sees a passing "closed" check as what it is.

**Open questions (the point of the item).**

- **What counts as closed.** A security group or a firewall that drops packets makes a connection **time out**. A **refusal** (TCP reset, ICMP port unreachable) means the packet reached the machine and nothing listened there: for the person who wants to prove a flow is blocked, that is a leak of the layout, not a success. The suggested rule is that `expect: close` passes on a timeout and **fails on a refusal**, and that any other error (a name that does not resolve, a network that is not reachable, a refused permission) fails too, with its own message. Whether a refusal should pass has to be decided in the spec, with a second value (`expect: refused`) as the likely answer for those who want it. The check on the host's side (`allow_nets`, `deny_nets`) is never an "outcome": a target the command refuses to probe stays an error under either value.
- **Retries.** A check that must fail should not retry past its timeout without need: the cost is the time out times the retries. The default of the bundle may need to differ for `close`.
- **Which protocols.** `tcp` and `udp` are clear (for `udp`, a timeout is how a closed port looks, so a closed UDP check passes whenever there is no answer, which proves little: the spec says so in the manual). `icmp` is clear. `ssh`, `http`, `https`, `tls`, `dtls`, `postgresql`, `spire` also connect first: the same rule applies to the connection; whether a failure after the connection (a bad certificate) counts as "open" is to be decided: the suggestion is yes, since the flow is open, and the other failure is not what `expect: close` is about.
- **Hooks.** The `AfterAttempt` hooks of item 12 see the outcome as seen, not as expected.

**Threat model to write.** A bundle that sets `expect: close` on a flow that is in fact open must fail visibly, never silently: the verdict and the report name both values. A hostile bundle from a remote place cannot widen the host's networks with it (it does not change `allow_nets` and `deny_nets`). A target that is down looks closed: the documentation says to run the bundle of open flows from the same source first, as devstack-mcp-server's checker does.

**Lab.** A server that drops, a server that refuses and a server that answers, each checked with `open` and with `close`, for every protocol that has a runner.

**On our side.** When it ships, devstack-mcp-server's lab test and `test/lab/netcheck/check-flows.sh` switch to one bundle per machine with `expect`, and the script is deleted.
