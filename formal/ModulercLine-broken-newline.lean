def escaped : List Char → List Char
  | [] => []
  | c :: cs => [c] ++ escaped cs

theorem hostile_name_stays_one_line :
    escaped ['E', '\n', 'a', '"'] = ['E', '\\', 'n', 'a', '\\', '"'] := by
  decide
