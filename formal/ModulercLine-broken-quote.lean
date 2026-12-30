def escaped : List Char → List Char
  | [] => []
  | '\n' :: cs => ['\\', 'n'] ++ escaped cs
  | c :: cs => [c] ++ escaped cs

theorem quote_is_escaped :
    escaped ['"'] = ['\\', '"'] := by
  decide
