MODULE GcAuto;
(* Allocate far past heap capacity without calling Gc.Collect explicitly.
   Each 200-cell Node plus its header is 201 cells. Three kept globals anchor
   the live set; DropOne allocates one dead node and returns, so when NEW hits
   the limit during DropOne the collector sees only the keep chain. The loop
   stops after the third automatic collection, leaving one post-collection
   allocation (201 cells) outside the last mark/free snapshot. *)

  IMPORT Gc, Heap;

  TYPE Node = POINTER TO RECORD next: Node; pad: ARRAY 199 OF INTEGER END;

  VAR keep: Node;
      drops, marked, live, free, topEnd, sum, ok: INTEGER;
      done, balanced, keptOk: BOOLEAN;

  PROCEDURE BuildKeep;
    VAR p: Node; i: INTEGER;
  BEGIN
    i := 0;
    WHILE i < 3 DO
      NEW(p); p.pad[0] := 10 + i; p.next := keep; keep := p; INC(i)
    END
  END BuildKeep;

  PROCEDURE DropOne;
    VAR p: Node;
  BEGIN
    NEW(p); p.pad[0] := 1
  END DropOne;

  PROCEDURE CheckKeep(): INTEGER;
    VAR p: Node; n, s: INTEGER;
  BEGIN
    n := 0; s := 0; p := keep;
    WHILE p # NIL DO
      s := s + p.pad[0];
      p := p.next; INC(n)
    END;
    IF n = 3 THEN RETURN s ELSE RETURN -1 END
  END CheckKeep;

BEGIN
  BuildKeep;
  drops := 0; done := FALSE;
  WHILE ~done DO
    IF Gc.Collections() >= 3 THEN done := TRUE
    ELSE
      DropOne; INC(drops);
      IF drops >= 500 THEN done := TRUE END
    END
  END;
  topEnd := Heap.Top();
  marked := Gc.Marked();
  live := Gc.LiveCells();
  free := Heap.FreeCells();
  sum := CheckKeep();
  keptOk := sum = 33;
  balanced := live + free + 201 = topEnd - Heap.Base();
  ok := 1;
  IF Gc.Collections() < 3 THEN ok := 0 END;
  IF marked # 3 THEN ok := 0 END;
  IF live # 603 THEN ok := 0 END;
  IF ~balanced THEN ok := 0 END;
  IF ~keptOk THEN ok := 0 END
END GcAuto.
