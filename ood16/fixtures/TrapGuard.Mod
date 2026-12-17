MODULE TrapGuard;
(* A downcast of an object whose dynamic type is not an extension of the
   target type must trap through the descriptor chain and report GUARD. *)
  TYPE Base* = POINTER TO BaseDesc;
       BaseDesc* = RECORD x*: INTEGER END;
       Ext* = POINTER TO ExtDesc;
       ExtDesc* = RECORD (BaseDesc) y*: INTEGER END;
  VAR b: Base; e: Ext; r: INTEGER;
BEGIN
  NEW(b); b.x := 1;
  e := b(Ext);
  r := e.y
END TrapGuard.
