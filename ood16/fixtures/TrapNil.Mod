MODULE TrapNil;
(* Dereferencing a NIL pointer must trap and report NIL. *)
  TYPE Node = POINTER TO RECORD x, y: INTEGER END;
  VAR p: Node; r: INTEGER;
BEGIN
  r := p.x
END TrapNil.
