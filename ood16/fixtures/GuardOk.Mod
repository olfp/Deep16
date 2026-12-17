MODULE GuardOk;
(* Successful IS tests and a downcast whose descriptor chain reaches ExtDesc. *)
  TYPE Base* = POINTER TO BaseDesc;
       BaseDesc* = RECORD x*: INTEGER END;
       Ext* = POINTER TO ExtDesc;
       ExtDesc* = RECORD (BaseDesc) y*: INTEGER END;
  VAR b: Base; e: Ext; r, isExt, isBase: INTEGER;
BEGIN
  NEW(e); e.x := 3; e.y := 4;
  b := e;
  IF b IS Ext THEN isExt := 1 ELSE isExt := 0 END;
  IF b IS Base THEN isBase := 1 ELSE isBase := 0 END;
  e := b(Ext);
  r := e.x + e.y
END GuardOk.
