# Comparator challenges

`formal/ComparatorChallenges/Model.lean` is the shared vocabulary.
Each challenge module imports its vocabulary and establishes the statements that the comparator checks against the solution module.
`formal/FuzzInputs.lean` imports the same vocabulary and establishes those statements.
`FailureCauses`, `FailuresPass`, `FailuresQuiet` and `FailuresUnresolved` each have a vocabulary of their own in `formal/ComparatorChallenges/NAMEModel.lean`.
`formal/NAME.lean` and `formal/ComparatorChallenges/NAME.lean` both import that vocabulary.
[Comparator](https://github.com/leanprover/comparator) checks that both modules state the same theorems.
It also checks that the solution uses only `propext`, `Quot.sound` and `Classical.choice`.

| Challenge | Theorems |
|---|---|
| `FuzzStep.lean` | `fuzz_step_is_safe`, `fuzz_step_is_bounded`, `corpus_then_empty_replayed` |
| `Scratch.lean` | `scratch_gate_stays_inside`, `scratch_gate_refuses_link` |
| `Records.lean` | `record_needs_every_field`, `record_first_empty_refuses`, `scalar_of_string_is_raw`, `under_prefix_keeps_boundary` |
| `Config.lean` | `policy_order_holds`, `policy_refuses_nul_comment`, `posix_offset_is_std_or_dst`, `metrics_render_round_trips` |
| `Reports.lean` | `utf8_rewrite_is_idempotent`, `one_line_drops_breaks`, `runs_json_drops_controls`, `lifecycle_json_drops_controls`, `bundle_key_separates_fields` |
| `Logs.lean` | `gzip_member_needs_header`, `date_bound_since_before_until` |
| `FailureCauses.lean` | `sumCounts_add`, `fold_sum`, `counts_sum_any`, `counts_sum_to_failed` |
| `FailuresPass.lean` | `width_covers_previous`, `width_covers_seen`, `failed_grows`, `count_empty`, `count_failed`, `count_other` |
| `FailuresQuiet.lean` | `other_scan_keeps_warnings`, `first_scan_keeps_warnings`, `scan_names_by_own_quiet` |
| `FailuresUnresolved.lean` | `one_row_per_pair`, `no_row_has_a_later_success`, `row_is_the_latest_failure`, `rows_keep_walk_order`, `every_open_failure_is_listed`, `sample_lists_its_open_failures` |

Each `.json` file names the challenge module, the solution module, the theorem names and the permitted axioms.

## Run the check

```sh
zig build comparator
```

`zig build formal` runs the same check in the same step as the existing Lean 4 and Temporal Logic of Actions checks.

Install `comparator`, `landrun` and `lean4export` on `PATH` to use Comparator.
Lean 4.34.1 is the pinned toolchain, so use the standalone Comparator.
`COMPARATOR` names another Comparator binary.

The same check by hand, from `formal/`:

```sh
lake build
lake env comparator ComparatorChallenges/Scratch.json
```

## Fallback

`formal/comparator_check.zig` uses its fallback when `comparator` is absent from `PATH`.
The fallback builds both modules with `lake build`.
It then exports each challenged theorem from the challenge module and from the solution module with `formal/ExportStatement.lean`.
The export contains the theorem's type, the declarations that type uses, and the axioms its derivation uses.
The fallback compares the two statements line by line and refuses any axiom outside the permitted list.
Before that comparison, the fallback removes the module path from each hygienic Lean name and keeps the number that follows it.
The exports are written to `.zig-cache/comparator-fallback/`.

`zig build comparator -Dcomparator-mode=fallback` forces the fallback.
`zig build comparator -Dcomparator-mode=comparator` requires `comparator` on `PATH`.

The fallback trusts the Lean kernel that built the solution.
Comparator is the stronger check and is used whenever it is installed.
