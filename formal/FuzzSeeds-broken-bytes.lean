inductive Payload where
  | empty
  | text
  | binary
  deriving DecidableEq, Repr

inductive FileName where
  | plain
  | binary
  deriving DecidableEq, Repr

inductive Store where
  | file
  | source
  deriving DecidableEq, Repr

structure Seed where
  store : Store
  payload : Payload
  deriving DecidableEq, Repr

structure CorpusFile where
  name : FileName
  payload : Payload
  deriving DecidableEq, Repr

def moveToSource (s : Seed) : Seed :=
  ⟨.source, .empty⟩

def raw (s : Seed) : Payload :=
  match s.store with
  | .file => s.payload
  | .source => s.payload

def checkFile (f : CorpusFile) : Bool :=
  match f.name, f.payload with
  | .binary, _ => false
  | .plain, .binary => false
  | .plain, .empty => true
  | .plain, .text => true

def testsRun (files : List CorpusFile) : Bool :=
  files.all checkFile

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
