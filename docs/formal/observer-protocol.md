# Observer protocol: TLA+ model

[`tla/modules/ObserverProtocol.tla`](../../tla/modules/ObserverProtocol.tla) models the push protocol of [remote-observer.md](../security/remote-observer.md) (issue #8): authorization and execution of operations on the host, failure, publishing, attacks on the repository, and the engine's acceptance and rejection.

A system composes it with its own hosts and bounds (`INSTANCE ObserverProtocol WITH ...`); the interface is in the module's header, the convention in [repositories.md](../architecture/repositories.md#reusable-modules).

```sh
make tla-check        # needs Java; runs both models below
```

| Model | Expected result |
|---|---|
| `ObserverProtocol.cfg` | No invariant or property violated (about 480 000 distinct states, a few seconds) |
| `ObserverProtocolNoSigner.cfg` | `Invariant Authenticity is violated`: the engine without signer check accepts a compromised host's commit for an honest host. This shows that `Authenticity` is not vacuous |

## State

| Variable | Meaning |
|---|---|
| `clock` | Time. Honest hosts stamp their snapshots with it; the engine checks freshness against it |
| `nextSeq[h]` | Sequence number of host `h`'s next snapshot |
| `spool[h]` | The latest unpublished snapshot of `h` (one at most: bounded retention) |
| `executed`, `rejected` | `<<host, operation>>` pairs the observer ran or refused |
| `branch[h]` | The commits on `obs/<h>`. A commit has the host of its path, its signer, `seq`, `gen` (generated at) and whether the data is `"real"` or `"fake"` |
| `last[h]` | What the engine last accepted for host `h` (attributed by path), with the time of acceptance |
| `forged`, `tampered` | Counters bounding the attacker's actions for TLC |

## Actions

| Action | Models |
|---|---|
| `Observe(h, op, ok)` | `sam-observe` asked to run `op`, by its schedule or a corrupted configuration. `op` outside `AllowedOps` is refused and runs nothing. `ok = FALSE` is a failed run (error, timeout, oversize, fatal): no snapshot |
| `Publish(h)` | `sam-publish` commits the spooled snapshot to `obs/<h>`, signed with `h`'s key. A failed push is a `Publish` that does not happen; the spool keeps the snapshot until a newer one replaces it. The model treats a push as atomic: a push the server takes and the publisher does not hear of (retried with the same commit) is not modelled |
| `Forge(b, p, s, n, g)` | A compromised host or the server pushes a made-up commit to branch `b`: any path, `seq` and time, signed with a key it holds (a compromised host's own) or unsigned |
| `Replay(f, t, i)` | The server pushes the `i`-th commit of branch `f` again, on branch `t` |
| `Rewind(b)` | The server drops the head of branch `b` |
| `Engine(b)` | The engine accepts the head of `obs/<b>` if `Acceptable`: path names `b`, signer is `b`, `seq` greater and `gen` not older than the last accepted for that host, `gen` not in the future and not older than `MaxAge`. Otherwise it rejects: no state change, a finding in the report |
| `Tick` | Time passes |

Compromised hosts run no honest observer in the model: everything they push is a `Forge`, which covers whatever their real observer could push.

## Safety

| Name | Kind | Statement |
|---|---|---|
| `NoForbiddenExecution` | invariant | The observer never executes an operation outside the compiled-in set |
| `RejectOnlyForbidden` | invariant | Only operations outside the set are refused |
| `Authenticity` | invariant | What the engine accepted for an honest host was produced by that host's observer and signed with its key |
| `Freshness` | invariant | Accepted snapshots were neither stale nor from the future when accepted |
| `RoleSeparation` | invariant | The unit with hardware access has neither network nor credential; the publishing unit has no hardware access |
| `Monotonic` | action property | Each acceptance for a host has a strictly greater `seq` and data not older than the previous one |
| `TypeOK` | invariant | Type correctness |

Each of the engine's checks is necessary. Removing one at a time from `Acceptable` and running TLC gave:

| Check removed | Violated |
|---|---|
| signer (`ObserverProtocolNoSigner.cfg`) | `Authenticity` |
| path names the branch's host | `Authenticity` (a compromised host writes an honest host's directory on its own branch) |
| `seq` greater | `Monotonic` |
| not older than `MaxAge` | `Freshness` |
| not in the future | `Freshness` |

## Implementation

`sam-verify` ([remote-observer.md](../security/remote-observer.md#the-engine-side-sam-verify)) implements `Engine(b)`; each clause of `Acceptable` has a finding and a test (`tests/test_verify.pl`):

| `Acceptable` | Finding | Rule |
|---|---|---|
| `c.path = b` | `path`, `record`, `namespace` | `obsv_tree_findings/4`, `obsv_record_findings/4`, `obsv_namespace_findings/4` (the tree is exactly the two files of the host's directory; every id of the snapshot is in the host's namespace) |
| `VerifySigner => c.signer = b` | `unsigned`, `signature`, `commit` | `obsv_parse_commit/2`, `obsv_signature_findings/3`; `ssh-keygen -Y verify -I <host id> -n git` |
| `c.seq > last[c.path].seq` | `replay` | `obsv_order_findings/4` |
| `c.gen >= last[c.path].gen` | `older` | `obsv_order_findings/4` |
| (the model has no history of the branch) | `fast_forward` | `obsv_order_findings/4`: `git merge-base --is-ancestor`; stronger than the model, which accepts a rewound head only if `seq` and `gen` also fail |
| `c.gen <= clock` | `future` | `obsv_time_findings/5`, tolerance `clock_skew_s` (the model has none) |
| `clock - c.gen <= MaxAge` | `stale` | `obsv_time_findings/5`, `max_snapshot_age_s` |
| `last` | the state file | `obsv_state_parse/2`, `obsv_state_json/2` |

The model abstracts what the implementation checks in addition: file sizes, the record and snapshot schemas, the digest, the commit form. `silent`, `stale` and `unknown_host` report what the model leaves to the absence of an `Engine` step.

## Abstractions and limits

- **Bounded.** Two hosts (one compromised), two snapshots per host, three time steps, one forged and one tampered commit. Larger bounds make the state space grow quickly; the bounds cover each attack at least once.
- **Signatures are abstract.** A commit carries its signer; the model assumes that only the holder of a key can sign with it and that verification is correct (`ssh-keygen -Y verify`, git).
- **Data is abstract.** `"real"` or `"fake"` stands for the content; parsing, schema validation and size limits are not modeled.
- **Capabilities are constants.** `RoleSeparation` states the design of the units; that systemd and the kernel enforce it is an assumption.
- **The engine reads only branch heads**, as `sam-verify` does (the commits between the last accepted one and the head are superseded, not verified).
- **Only safety.** No liveness: the model does not claim that observations eventually arrive (network, server and timers are outside the engine's control). Staleness is reported by the engine instead.
- **Not verified:** that OS utilities or hardware firmware are free of side effects when the allowed operations run. See [observer-threat-model.md](../security/observer-threat-model.md).
