/-
  Data invariants for escapeLua in src/lifecycle.zig.
  formatModulerc calls escapeLua before it writes a comment line.
-/

def escaped : List Char → List Char
  | [] => []
  | c :: cs =>
      (if c == '\n' then ['\\', 'n']
       else if c == '"' then ['\\', '"']
       else [c]) ++ escaped cs

def hasNewline : List Char → Bool
  | [] => false
  | '\n' :: _ => true
  | _ :: cs => hasNewline cs

theorem hostile_name_stays_one_line :
    escaped ['E', '\n', 'a', '"'] = ['E', '\\', 'n', 'a', '\\', '"'] := by
  decide

theorem hostile_name_has_no_raw_newline :
    hasNewline (escaped ['E', '\n', '"']) = false := by
  decide

theorem quote_is_escaped :
    escaped ['"'] = ['\\', '"'] := by
  decide
