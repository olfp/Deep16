MODULE GcTest;
  IMPORT Gc;
  TYPE Node = POINTER TO RECORD next: Node; v: INTEGER END;
  VAR r, m: INTEGER;
  PROCEDURE Probe(): INTEGER;
    VAR p: Node;
  BEGIN
    NEW(p);
    p.v := 7;
    Gc.Collect;
    RETURN p.v
  END Probe;
BEGIN
  r := Probe();
  m := Gc.Marked()
END GcTest.
