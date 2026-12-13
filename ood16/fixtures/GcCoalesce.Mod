MODULE GcCoalesce;
  IMPORT Gc, Heap;
  TYPE Small = POINTER TO RECORD v, w: INTEGER END;        (* 3-cell block *)
       Big   = POINTER TO RECORD a, b, c, d: INTEGER END;  (* 5-cell block *)
  VAR big: Big; t0, t1: INTEGER; merged: BOOLEAN;
  PROCEDURE Drop1;
    VAR p: Small;
  BEGIN NEW(p); p.v := 1 END Drop1;
  PROCEDURE Drop2;
    VAR p: Small;
  BEGIN NEW(p); p.v := 2 END Drop2;
BEGIN
  Drop1; Drop2;           (* adjacent 3-cell blocks, both unreachable *)
  t0 := Heap.Top();
  Gc.Collect;             (* should merge into one 6-cell block *)
  NEW(big);               (* 5 cells: fits only if merged *)
  t1 := Heap.Top();
  merged := t1 = t0
END GcCoalesce.
