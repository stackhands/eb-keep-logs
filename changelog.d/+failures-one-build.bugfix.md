`failures` lists each failed build without keeping the whole list.
The text report still leads with the count and the same columns.
`--json` still prints one document.
Each failures scan keeps its own quiet state.
Setting one scan quiet leaves the other scan's warnings as they were.
