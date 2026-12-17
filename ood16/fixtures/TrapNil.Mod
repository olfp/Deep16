MODULE TrapNil;
(* Dereferencing a NIL pointer must trap through the ILL vector. *)
  TYPE Node = POINTER TO RECORD x, y: INTEGER END;
  VAR p: Node; r: INTEGER;
BEGIN
  r := p.x
END TrapNil.
