---- MODULE System ----
(* A valid system whose composition does not hold (make tla-system-test): *)
(* its engine does not check commit signers, so a compromised host writes *)
(* the observations of an honest one and TLC reports "Invariant           *)
(* Authenticity is violated".                                             *)
EXTENDS Naturals

\* The hosts and operations, as TLC model values (System.cfg).
CONSTANTS Hosts, Compromised, Ops, AllowedOps

\* The protocol's state, under the module's names.
VARIABLES clock, nextSeq, spool, executed, rejected, branch, last, forged, tampered

\* Small bounds; the engine does NOT check signers.
Obs == INSTANCE ObserverProtocol
       WITH MaxSeq <- 2, MaxTime <- 2, MaxAge <- 1,
            MaxForged <- 1, MaxTamper <- 1, VerifySigner <- FALSE

Spec == Obs!Spec

TypeOK               == Obs!TypeOK
NoForbiddenExecution == Obs!NoForbiddenExecution
Authenticity         == Obs!Authenticity
Freshness            == Obs!Freshness
Monotonic            == Obs!Monotonic
====
