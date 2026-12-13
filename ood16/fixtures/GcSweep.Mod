MODULE GcSweep;
  IMPORT SYSTEM, Gc;
  TYPE Node = POINTER TO RECORD v, w: INTEGER END;
  VAR a, c: Node; m, ra, rc: INTEGER;
  PROCEDURE Drop;
    VAR p: Node;
  BEGIN
    NEW(p); p.v := 7; p.w := 8          (* abandoned: only p ever holds it *)
  END Drop;
BEGIN
  NEW(a); a.v := 1;
  Drop;
  Gc.Collect;
  m := Gc.Marked();
  NEW(c); c.v := 3; c.w := 4;
  ra := SYSTEM.VAL(INTEGER, a);
  rc := SYSTEM.VAL(INTEGER, c)
END GcSweep.
