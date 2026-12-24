def escaped : List Char → List Char
  | [] => []
  | c :: cs => [c] ++ escaped cs

def hasNewline : List Char → Bool
  | [] => false
  | '\n' :: _ => true
  | _ :: cs => hasNewline cs

theorem hostile_name_has_no_raw_newline :
    hasNewline (escaped ['E', '\n', '"']) = false := by
  decide
