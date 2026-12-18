-- Model of one PairingHandshake. Each event represents a validated v2 envelope,
-- except proof (a locally generated valid proof) and cancel (close this channel).
inductive Phase where
  | request | options | configuration | waiting | proof | complete
  deriving DecidableEq

inductive Event where
  | ack11 | ack20 | ack31 | proof | ack41 | cancel
  deriving DecidableEq

open Phase

def step : Phase → Event → Option Phase
  | request, .ack11 => some options
  | options, .ack20 => some configuration
  | configuration, .ack31 => some waiting
  | waiting, .proof => some Phase.proof
  | Phase.proof, .ack41 => some complete
  | _, _ => none

-- A rejected input cannot advance this connection. A retry starts a fresh trace.
def run : Phase → List Event → Option Phase
  | p, [] => some p
  | p, e :: rest => (step p e).bind (fun q => run q rest)

def remaining : Phase → List Event
  | request => [.ack11, .ack20, .ack31, .proof, .ack41]
  | options => [.ack20, .ack31, .proof, .ack41]
  | configuration => [.ack31, .proof, .ack41]
  | waiting => [.proof, .ack41]
  | Phase.proof => [.ack41]
  | complete => []

-- For any length, acceptance is equivalent to receiving exactly the remaining
-- handshake. This includes the negative cases of cancellation and replay.
theorem onlyOrderedApproval (p : Phase) (events : List Event) :
    run p events = some complete ↔ events = remaining p := by
  induction events generalizing p with
  | nil => cases p <;> simp [run, remaining]
  | cons e rest ih =>
    cases p <;> cases e <;> simp [run, step, ih, remaining]
