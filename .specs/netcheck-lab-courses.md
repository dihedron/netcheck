# netcheck: the lab built by sidereal courses

**Status:** proposed 2026-12-23, for review. References: veho's, ligo's and drun's labs, which made the same move (`.specs/*-lab-courses.md` there); the LXD plugin (sidereal `.specs/sidereal-lxd-plugin.md`).

## 1. Purpose and scope

`lab.sh up` built the lab with `lxc` commands and a provisioning script run through `lxc exec`. It now runs a sidereal course, `test/lab/courses/up.star`: it says what the lab is, applies only the differences, and a second `up` changes nothing. Where the course needs something sidereal or its LXD plugin lacks, they get it.

The course covers the host's LXD (pool, the networks `nclab` and `ncsrv`, project, the VMs `nc-fw`, `nc-servers`, `nc-client`) and what runs in the VMs: the router's address, sysctls and nftables chain `faults`; the routes through it; the servers of `nc-servers` (nginx, the socat and DTLS servers, Redis, Consul, a Kerberos KDC, Apache with SPNEGO); the client's names, CA, Kerberos and the password of `probe`.

**Stays in shell:** `lab.sh` as the interface, `deploy`, `test`, `soak`, `dtls-stress`, `status`, `ssh`; the PKI (`go run ./test/lab/pki`), the Kerberos passwords, the SSH key and the build of `dtlsd`, made by `lab.sh` into `test/lab/.state` (it was `build/lab`: a course reads only files of its project).

## 2. Decisions

| Decision | Choice | Why |
| --- | --- | --- |
| Tool | sidereal 0.3.0 or later and its LXD plugin 0.1.5, pinned in `test/lab/sidereal.lock` | 0.1.5 reports exec statuses 127 and 126 (§6) |
| Reaching the VMs | `nc-fw` and `nc-servers` by SSH as `deploy` (cloud-init adds it, host keys read through LXD); `nc-client` through LXD (`lxd.exec`, `lxd.file_put`) | The client must have no sudo: the package under test must not depend on it |
| Pool on the host | `LAB_STORAGE_SOURCE` names the pool's directory; on this host a dataset of the ZFS pool of `/data` (`LAB_POOL_DRIVER=zfs`, `data/netcheck-lab`), through `lab.local.env` | The host's root file system is nearly full |
| Consul | `file.download` of the pinned release, checked against its SHA-256, unpacked once per version | As before |
| Secrets | The Kerberos passwords through `secret_env` and `lxd.file_put(secret_data = ...)` | No password in events |

## 3. Requirements

- **R1.** `lab.sh up` on a host without the lab builds it; after `lab.sh deploy`, `lab.sh test` passes.
- **R2.** A second `lab.sh up` reports no change.
- **R3.** `down` removes only objects tagged `user.netcheck-lab=yes`, and only with `-p destroy=` the project's name, passed after the prompt.
- **R4.** `nc-client` has no sudo.
- **R5.** No password or key appears in the course's output, its events or the logbook.

## 4. Threat model

| Threat | Mitigation | Residual risk |
| --- | --- | --- |
| A course removes something of the host's that is not the lab's | The endpoint changes and deletes only tagged objects; `down.star` needs the project's name | A tag is a config key anyone with access to LXD can set |
| A Kerberos password leaks | `secret_env`, `secret_data`; inside `nc-servers`, `kdb5_util` and `kadmin.local` take them as arguments (they read passwords from a terminal only) | Visible to root of the VM while the command runs, as before |
| A download is replaced | Consul's SHA-256 is pinned in the course's parameters | Trust in the pinned value |
| SSH accepts a host it should not | Host keys come from the VMs through LXD's API | The LXD API is the root of trust, as `lxc exec` was |

## 5. Results

`up` from scratch, then twice more with no change; `deploy` and `test`: the acceptance suite passes.

## 6. What the rebuild changed in sidereal

| Gap | Fix |
| --- | --- |
| LXD fails the exec operation of a command that exits with 127 or 126, so `sh -c 'command -v sudo'` under dash failed the course instead of giving its status | `lxd.exec` and `lxd.exec_query` read the status from the failed operation (plugin PR #20, 0.1.5) |
