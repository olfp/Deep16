MODULE GcSplit;
  IMPORT Gc, Heap;
  TYPE Big  = POINTER TO RECORD a, b, c, d, e: INTEGER END;   (* 6-cell block *)
       Tiny = POINTER TO RECORD v: INTEGER END;               (* 2-cell block *)
  VAR t0, t1, t2: INTEGER; small1, small2: Tiny; split: BOOLEAN;
  PROCEDURE DropBig;
    VAR p: Big;
  BEGIN NEW(p); p.a := 1 END DropBig;
BEGIN
  DropBig;                 (* a 6-cell block, then abandoned *)
  Gc.Collect;
  t0 := Heap.Top();
  NEW(small1);             (* 2 cells from the 6-cell hole *)
  NEW(small2);             (* 2 more: only fits if the first split it *)
  t1 := Heap.Top();
  split := t1 = t0
END GcSplit.
