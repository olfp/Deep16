MODULE GcSweep2;
  IMPORT Gc, Heap;
  TYPE Node = POINTER TO RECORD v, w: INTEGER END;
  VAR a, b, c: Node; m, t0, t1: INTEGER; reused: BOOLEAN;
  PROCEDURE Make(): Node;
    VAR p: Node;
  BEGIN
    NEW(p); p.v := 2; p.w := 9; RETURN p
  END Make;
BEGIN
  NEW(a); a.v := 1;
  b := Make();          (* through a temporary the caller then pops *)
  b := NIL;
  t0 := Heap.Top();
  Gc.Collect;
  m := Gc.Marked();
  NEW(c); c.v := 3;
  t1 := Heap.Top();
  reused := t1 = t0     (* no bump means the freed block was reused *)
END GcSweep2.
