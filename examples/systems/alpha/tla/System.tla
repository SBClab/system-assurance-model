---- MODULE System ----
(***************************************************************************)
(* alpha's composition (issue #20): the engine's observer protocol over    *)
(* two of alpha's hosts, one of them compromised. ObserverProtocol comes   *)
(* from the engine (make tla-system puts engine/tla/modules on the TLA+    *)
(* library path); its interface is in the header of that module.           *)
(***************************************************************************)
EXTENDS Naturals

\* The hosts and operations of alpha, as TLC model values (System.cfg).
CONSTANTS Hosts, Compromised, Ops, AllowedOps

\* The protocol's state, under the module's names.
VARIABLES clock, nextSeq, spool, executed, rejected, branch, last, forged, tampered

\* alpha's bounds for TLC; the engine checks every signer (VerifySigner).
Obs == INSTANCE ObserverProtocol
       WITH MaxSeq <- 2, MaxTime <- 2, MaxAge <- 1,
            MaxForged <- 1, MaxTamper <- 1, VerifySigner <- TRUE

Spec == Obs!Spec

TypeOK               == Obs!TypeOK
NoForbiddenExecution == Obs!NoForbiddenExecution
Authenticity         == Obs!Authenticity
Freshness            == Obs!Freshness
Monotonic            == Obs!Monotonic
====
