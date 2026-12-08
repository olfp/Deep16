\ screens/flash/devedit.fth - device-aware list/edit, loaded after the editor.
\
\ The editor defines list and edit to parse the next input token themselves.
\ This module redefines both to route SD: through the FAT module while keeping
\ the editor's BF behaviour, then flushes the header cache so the new bodies
\ are visible. Load it after the editor, dev and the SD module:
\     s" edit" need   s" dev" need   s" sd-expansion" need   s" devedit" need

: bf-list ( a u -- ) find type-slice ;
: bf-edit ( a u -- ) find text-edit ;

: list ( "name" -- )
  parse-target
  dup 0< if drop bf-list exit then
  dup 0= if drop bf-list exit then
  drop
  dup 0= if ." list: missing name" cr 2drop exit then
  sd-list-xt @ execute ;

: edit ( "name" -- )
  parse-target
  dup 0< if drop bf-edit exit then
  dup 0= if drop bf-edit exit then
  drop
  dup 0= if ." edit: missing name" cr 2drop exit then
  sd-edit-xt @ execute ;

\ Re-publish the current head to a scratch cell: dict-publish clears the
\ header cache without moving the dictionary, so the redefinitions above win.
variable de-head drop
here de-head 0 dict-publish
