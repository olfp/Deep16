MODULE GcTest2;
  IMPORT Gc;
  TYPE Node = POINTER TO RECORD v: INTEGER END;
  VAR head: Node; r, m: INTEGER;
BEGIN
  NEW(head);
  head.v := 9;
  Gc.Collect;
  r := head.v;
  m := Gc.Marked()
END GcTest2.
