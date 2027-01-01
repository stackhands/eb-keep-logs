import ComparatorChallenges.FuzzSeedsModel

theorem moved_seed_keeps_bytes (s : Store) (p : Payload) :
    raw (moveToSource ⟨s, p⟩) = p := by
  cases s <;> cases p <;> decide

theorem moved_seed_is_in_source (s : Store) (p : Payload) :
    (moveToSource ⟨s, p⟩).store = .source := by
  cases s <;> cases p <;> decide

theorem binary_name_refused (p : Payload) :
    checkFile ⟨.binary, p⟩ = false := by
  cases p <;> decide

theorem binary_content_refused (n : FileName) :
    checkFile ⟨n, .binary⟩ = false := by
  cases n <;> decide

theorem plain_file_accepted :
    checkFile ⟨.plain, .text⟩ = true := by
  decide

theorem tests_wait_for_corpus (n : FileName) (p : Payload) :
    testsRun [⟨.plain, .text⟩, ⟨n, p⟩] = checkFile ⟨n, p⟩ := by
  cases n <;> cases p <;> decide
