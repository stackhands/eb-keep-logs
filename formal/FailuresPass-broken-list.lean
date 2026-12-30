def countFailures : List Bool → Nat
  | [] => 0
  | true :: rest => countFailures rest + 1
  | false :: rest => countFailures rest

theorem count_drops_failed : countFailures [true] = 0 := by
  decide
