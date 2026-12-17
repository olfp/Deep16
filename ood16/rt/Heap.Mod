MODULE Heap;
(* The public allocator. HeapCore owns the state and one allocation attempt;
   this wrapper adds the collection-on-exhaustion retry and the fatal HEAP!
   exit when nothing can be reclaimed. *)

  IMPORT HeapCore, Gc, Rt;

  VAR
    collecting: BOOLEAN;

  PROCEDURE Base*(): INTEGER;
  BEGIN
    RETURN HeapCore.Base()
  END Base;

  PROCEDURE Top*(): INTEGER;
  BEGIN
    RETURN HeapCore.Top()
  END Top;

  PROCEDURE FreeCells*(): INTEGER;
  BEGIN
    RETURN HeapCore.FreeCells()
  END FreeCells;

  PROCEDURE SetFree*(p: INTEGER);
  BEGIN
    HeapCore.SetFree(p)
  END SetFree;

  PROCEDURE Alloc*(size: INTEGER): INTEGER;
    VAR p: INTEGER;
  BEGIN
    p := HeapCore.Alloc(size);
    IF p # 0 THEN RETURN p END;
    (* A failed attempt may be reclaimable dead data. Collect once and retry;
       a nested failure inside the collector is fatal (the collector itself
       does not allocate, but a malformed collector hook must not recurse). *)
    IF size = 0 THEN Rt.Fail END;
    IF collecting THEN Rt.Fail END;
    collecting := TRUE;
    Gc.Collect;
    collecting := FALSE;
    p := HeapCore.Alloc(size);
    IF p = 0 THEN Rt.Fail END;
    RETURN p
  END Alloc;

BEGIN
  collecting := FALSE
END Heap.
