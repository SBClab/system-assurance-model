--------------------------- MODULE ObserverProtocol ---------------------------
(***************************************************************************)
(* The push-model observer protocol (issue #8).                            *)
(* See docs/formal/observer-protocol.md for the mapping to the design and  *)
(* docs/security/remote-observer.md for the design itself.                 *)
(*                                                                         *)
(* Each observed host runs two units. sam-observe (hardware, no network)   *)
(* executes operations of the compiled-in set and writes one snapshot to   *)
(* its spool. sam-publish (network and push credential, no hardware) turns *)
(* the spool into a commit signed with the host's key and pushes it to the *)
(* host's branch obs/<host> of the observations repository. The engine     *)
(* reads the head of each branch and accepts or rejects it.                *)
(*                                                                         *)
(* Attackers: a compromised host (holds its own key only) and the git      *)
(* server (holds no key) forge commits on any branch; the server also      *)
(* replays, copies and rewinds commits. Network failure is the absence of  *)
(* a Publish step, a failed or timed-out operation is Observe(_, _, FALSE).*)
(*                                                                         *)
(* Interface (docs/architecture/repositories.md#reusable-modules):         *)
(*   CONSTANTS  Hosts, Compromised, Ops, AllowedOps: the system's hosts    *)
(*              and operations; MaxSeq, MaxTime, MaxAge, MaxForged,        *)
(*              MaxTamper: bounds for TLC; VerifySigner: TRUE              *)
(*   VARIABLES  clock, nextSeq, spool, executed, rejected, branch, last,   *)
(*              forged, tampered: declare them under these names           *)
(*   Spec       Init /\ [][Next]_vars                                      *)
(*   Invariants TypeOK, NoForbiddenExecution, RejectOnlyForbidden,         *)
(*              Authenticity, Freshness, RoleSeparation                    *)
(*   Properties Monotonic                                                  *)
(* Example: examples/systems/alpha/tla/System.tla.                         *)
(***************************************************************************)
EXTENDS Naturals, Sequences

CONSTANTS
    Hosts,          \* observed hosts; a host's name is also the name of its signing key
    Compromised,    \* hosts whose root account the attacker controls
    Ops,            \* every operation name anyone could ask for
    AllowedOps,     \* the compiled-in operation set
    MaxSeq,         \* snapshots per host (bound for TLC)
    MaxTime,        \* last clock tick (bound for TLC)
    MaxAge,         \* the engine's freshness limit, in ticks
    MaxForged,      \* forged commits (bound for TLC)
    MaxTamper,      \* server replays, copies and rewinds (bound for TLC)
    VerifySigner    \* the engine checks the signer; FALSE only in the negative model

ASSUME /\ Compromised \subseteq Hosts
       /\ AllowedOps \subseteq Ops
       /\ MaxSeq \in Nat \ {0}
       /\ MaxTime \in Nat /\ MaxAge \in Nat
       /\ MaxForged \in Nat /\ MaxTamper \in Nat
       /\ VerifySigner \in BOOLEAN

Honest   == Hosts \ Compromised
Unsigned == "unsigned"
Signers  == Hosts \cup {Unsigned}

\* The capabilities of the two units (systemd unit settings, FreeBSD users).
Roles == {"observe", "publish"}
Caps  == [r \in Roles |-> IF r = "observe" THEN {"hardware"}
                                           ELSE {"network", "credential"}]

\* path: the host directory the commit writes (observations/<path>/);
\* data: "real" if an honest observer produced it, "fake" if an attacker made it up.
Commit == [path: Hosts, signer: Signers, seq: 1..MaxSeq, gen: 0..MaxTime,
           data: {"real", "fake"}]
NoSnapshot == [seq |-> 0, gen |-> 0]
Nothing    == [seq |-> 0, gen |-> 0, at |-> 0, signer |-> Unsigned, data |-> "none"]

VARIABLES
    clock,      \* the engine's clock; honest hosts stamp snapshots with it
    nextSeq,    \* per host: sequence number of the next snapshot
    spool,      \* per host: the latest unpublished snapshot (bounded retention: one)
    executed,   \* <<host, op>> pairs the observer executed
    rejected,   \* <<host, op>> pairs the observer refused
    branch,     \* per host: the commits on obs/<host>, oldest first
    last,       \* per host: the snapshot the engine accepted last
    forged,     \* forged commits so far
    tampered    \* server replays, copies and rewinds so far

vars == <<clock, nextSeq, spool, executed, rejected, branch, last, forged, tampered>>

TypeOK ==
    /\ clock \in 0..MaxTime
    /\ nextSeq \in [Hosts -> 1..(MaxSeq + 1)]
    /\ spool \in [Hosts -> {NoSnapshot} \cup [seq: 1..MaxSeq, gen: 0..MaxTime]]
    /\ executed \subseteq Hosts \X Ops
    /\ rejected \subseteq Hosts \X Ops
    /\ branch \in [Hosts -> Seq(Commit)]
    /\ last \in [Hosts -> {Nothing} \cup [seq: 1..MaxSeq, gen: 0..MaxTime, at: 0..MaxTime,
                                          signer: Signers, data: {"real", "fake"}]]
    /\ forged \in 0..MaxForged
    /\ tampered \in 0..MaxTamper

Init ==
    /\ clock = 0
    /\ nextSeq = [h \in Hosts |-> 1]
    /\ spool = [h \in Hosts |-> NoSnapshot]
    /\ executed = {}
    /\ rejected = {}
    /\ branch = [h \in Hosts |-> <<>>]
    /\ last = [h \in Hosts |-> Nothing]
    /\ forged = 0
    /\ tampered = 0

Tick ==
    /\ clock < MaxTime
    /\ clock' = clock + 1
    /\ UNCHANGED <<nextSeq, spool, executed, rejected, branch, last, forged, tampered>>

\* sam-observe asked to run op (by its schedule or a corrupted configuration).
\* An operation outside the compiled-in set is refused and runs nothing.
\* ok = FALSE: the run failed (error, timeout, oversized output) and leaves no snapshot.
Observe(h, op, ok) ==
    /\ "hardware" \in Caps["observe"]
    /\ nextSeq[h] <= MaxSeq
    /\ IF op \in AllowedOps
         THEN /\ executed' = executed \cup {<<h, op>>}
              /\ rejected' = rejected
              /\ IF ok
                   THEN /\ spool' = [spool EXCEPT ![h] = [seq |-> nextSeq[h], gen |-> clock]]
                        /\ nextSeq' = [nextSeq EXCEPT ![h] = @ + 1]
                   ELSE UNCHANGED <<spool, nextSeq>>
         ELSE /\ rejected' = rejected \cup {<<h, op>>}
              /\ UNCHANGED <<executed, spool, nextSeq>>
    /\ UNCHANGED <<clock, branch, last, forged, tampered>>

\* sam-publish: commit the spooled snapshot, signed with the host's key, to obs/<h>.
\* A push that fails (network, rejected non-fast-forward) is a Publish that does not
\* happen: the spool keeps the snapshot until a newer one replaces it.
Publish(h) ==
    /\ {"network", "credential"} \subseteq Caps["publish"]
    /\ spool[h] # NoSnapshot
    /\ branch' = [branch EXCEPT ![h] = Append(@, [path |-> h, signer |-> h,
                     seq |-> spool[h].seq, gen |-> spool[h].gen, data |-> "real"])]
    /\ spool' = [spool EXCEPT ![h] = NoSnapshot]
    /\ UNCHANGED <<clock, nextSeq, executed, rejected, last, forged, tampered>>

\* A compromised host or the server pushes a made-up commit to branch b: any path,
\* sequence number and time, signed with a key it holds or not signed at all.
Forge(b, p, s, n, g) ==
    /\ forged < MaxForged
    /\ s \in Compromised \cup {Unsigned}
    /\ branch' = [branch EXCEPT ![b] = Append(@, [path |-> p, signer |-> s,
                     seq |-> n, gen |-> g, data |-> "fake"])]
    /\ forged' = forged + 1
    /\ UNCHANGED <<clock, nextSeq, spool, executed, rejected, last, tampered>>

\* The server pushes the i-th commit of branch f again, on branch t (replay if f = t).
Replay(f, t, i) ==
    /\ tampered < MaxTamper
    /\ i \in 1..Len(branch[f])
    /\ branch' = [branch EXCEPT ![t] = Append(@, branch[f][i])]
    /\ tampered' = tampered + 1
    /\ UNCHANGED <<clock, nextSeq, spool, executed, rejected, last, forged>>

\* The server drops the head of branch b (a rollback, which branch protection forbids).
Rewind(b) ==
    /\ tampered < MaxTamper
    /\ Len(branch[b]) > 0
    /\ branch' = [branch EXCEPT ![b] = SubSeq(@, 1, Len(@) - 1)]
    /\ tampered' = tampered + 1
    /\ UNCHANGED <<clock, nextSeq, spool, executed, rejected, last, forged>>

\* The engine's checks of the head commit c of branch obs/<b>. The engine reads the
\* files, so it attributes the data to the host of the path, c.path.
Acceptable(b, c) ==
    /\ c.path = b                          \* a branch writes only its own host directory
    /\ VerifySigner => c.signer = b        \* signed by the branch host's key (allowed_signers)
    /\ c.seq > last[c.path].seq            \* no replay, no rollback
    /\ c.gen >= last[c.path].gen
    /\ c.gen <= clock                      \* not from the future
    /\ clock - c.gen <= MaxAge             \* not stale

\* The engine accepts the head of obs/<b>. A head that is not Acceptable is
\* rejected: no state changes (the engine reports it as a finding).
Engine(b) ==
    /\ Len(branch[b]) > 0
    /\ LET c == branch[b][Len(branch[b])] IN
         /\ Acceptable(b, c)
         /\ last' = [last EXCEPT ![c.path] = [seq |-> c.seq, gen |-> c.gen, at |-> clock,
                                              signer |-> c.signer, data |-> c.data]]
    /\ UNCHANGED <<clock, nextSeq, spool, executed, rejected, branch, forged, tampered>>

Next ==
    \/ Tick
    \* a compromised host runs no honest observer: everything it pushes is a Forge
    \/ \E h \in Honest, op \in Ops, ok \in BOOLEAN : Observe(h, op, ok)
    \/ \E h \in Honest : Publish(h)
    \/ \E h \in Hosts : Engine(h) \/ Rewind(h)
    \/ \E b, p \in Hosts, s \in Signers, n \in 1..MaxSeq, g \in 0..MaxTime : Forge(b, p, s, n, g)
    \/ \E f, t \in Hosts, i \in 1..MaxSeq + MaxForged + MaxTamper : Replay(f, t, i)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Safety *)

\* The observer never executes an operation outside the compiled-in set.
NoForbiddenExecution == \A e \in executed : e[2] \in AllowedOps

\* Every refusal was of an operation outside the set (nothing allowed is refused).
RejectOnlyForbidden == \A e \in rejected : e[2] \notin AllowedOps

\* What the engine accepted for an honest host was produced by that host's observer
\* and signed with its key: neither a compromised host nor the server can feed it.
Authenticity ==
    \A h \in Honest : last[h] # Nothing => last[h].data = "real" /\ last[h].signer = h

\* Accepted snapshots were neither stale nor from the future when accepted.
Freshness ==
    \A h \in Hosts : last[h] # Nothing =>
        /\ last[h].gen <= last[h].at
        /\ last[h].at - last[h].gen <= MaxAge

\* The unit that touches hardware has no network and no credential; the unit
\* that pushes has no hardware access.
RoleSeparation ==
    /\ Caps["observe"] \cap {"network", "credential"} = {}
    /\ Caps["publish"] \cap {"hardware"} = {}

\* Each acceptance moves forward: strictly newer sequence number, never older data.
Monotonic ==
    [][\A h \in Hosts : last'[h] # last[h] =>
            /\ last'[h].seq > last[h].seq
            /\ last'[h].gen >= last[h].gen]_last
=============================================================================
