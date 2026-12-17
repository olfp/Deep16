MODULE GcStress;
(* Allocate more than the heap can hold, forcing several collections, and
   check the collector and allocator accounts against each other. Each live
   Node is 41 cells: the header plus next and a 39-cell pad. The three kept
   globals anchor the mark phase; each 100-node batch (4,100 cells) is
   abandoned before the collect. After the first pass the coalesced free block
   serves every later batch, so the heap top does not move again. *)

  IMPORT Gc, Heap;

  TYPE Node = POINTER TO RECORD next: Node; pad: ARRAY 39 OF INTEGER END;

  VAR keep: Node;
      collections, markedSum, liveAtEnd, freeAtEnd: INTEGER;
      totalCells, topFirst, topEnd, ok: INTEGER;
      reused, balanced: BOOLEAN;

  PROCEDURE BuildKeep;
    VAR p: Node; i: INTEGER;
  BEGIN
    i := 0;
    WHILE i < 3 DO
      NEW(p); p.pad[0] := i; p.next := keep; keep := p; INC(i)
    END
  END BuildKeep;

  PROCEDURE Batch;
    VAR p, q: Node; i: INTEGER;
  BEGIN
    p := NIL;
    i := 0;
    WHILE i < 100 DO
      NEW(q); q.pad[0] := i; q.next := p; p := q; INC(i)
    END
  END Batch;

BEGIN
  BuildKeep;
  collections := 0; markedSum := 0; totalCells := 0;
  WHILE collections < 7 DO
    Batch;
    Gc.Collect;
    markedSum := markedSum + Gc.Marked();
    totalCells := totalCells + 4100;
    IF collections = 0 THEN topFirst := Heap.Top() END;
    INC(collections)
  END;
  topEnd := Heap.Top();
  liveAtEnd := Gc.LiveCells();
  freeAtEnd := Heap.FreeCells();
  reused := topEnd = topFirst;
  balanced := liveAtEnd + freeAtEnd = topEnd - Heap.Base();
  ok := 1;
  IF markedSum # 21 THEN ok := 0 END;
  IF liveAtEnd # 123 THEN ok := 0 END;
  IF ~reused THEN ok := 0 END;
  IF ~balanced THEN ok := 0 END;
  IF totalCells <= 24000 THEN ok := 0 END
END GcStress.
