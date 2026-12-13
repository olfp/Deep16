MODULE Gc;
(* Mark phase over the DS heap.
   Roots come from the frame area: SP upward. Objects are found through the
   header cell NEW writes in front of each one, which holds its descriptor;
   the descriptor's bitmap says which cells are pointers.
   There is no sweep yet - nothing frees - so this proves the mark walk and
   leaves the free list for later. *)

  IMPORT SYSTEM, Rt, Heap;

  CONST
    DataLo = 2000H;   (* the linker's first module data base *)
    StackTop = 1800H; (* where the stack starts, clear of the code *)

  VAR
    heapLo, heapHi: INTEGER;
    marked: INTEGER;

  PROCEDURE MemAt(a: INTEGER): INTEGER;
    VAR v: INTEGER;
  BEGIN SYSTEM.GET(a, v); RETURN v
  END MemAt;

  PROCEDURE MemPut(a, v: INTEGER);
  BEGIN SYSTEM.PUT(a, v)
  END MemPut;

  (* Bit i of w, for i in 0..15. LSH takes a constant count only, so the bit is
     walked up by doubling - at most fifteen times. *)
  PROCEDURE BitSet(w, i: INTEGER): BOOLEAN;
    VAR t, k: INTEGER;
  BEGIN
    t := w; k := i;
    WHILE k < 15 DO t := t * 2; INC(k) END;
    RETURN t < 0
  END BitSet;

  PROCEDURE Mark(p: INTEGER);
    VAR h, d, size, k, w: INTEGER;
  BEGIN
    IF p < heapLo THEN RETURN END;
    IF p >= heapHi THEN RETURN END;
    h := MemAt(p - 1);
    (* a header holds a descriptor address, which lives in the data area just
       below the heap; anything else means p was not an object *)
    IF h < DataLo THEN RETURN END;
    IF h >= heapLo THEN RETURN END;
    IF (h - (h DIV 2) * 2) = 1 THEN RETURN END;   (* already marked *)
    MemPut(p - 1, h + 1);
    INC(marked);
    d := h;
    size := MemAt(d);
    k := 0;
    WHILE k < size DO
      w := MemAt(d + 1 + (k DIV 16));
      IF BitSet(w, k - (k DIV 16) * 16) THEN Mark(MemAt(p + k)) END;
      INC(k)
    END
  END Mark;

  PROCEDURE Marked*(): INTEGER;
  BEGIN RETURN marked
  END Marked;

  PROCEDURE Collect*;
    VAR i: INTEGER;
  BEGIN
    marked := 0;
    heapHi := Rt.HeapTop();
    i := Rt.SP();
    WHILE i < StackTop DO Mark(Rt.StackGet(i)); INC(i) END
  END Collect;

BEGIN
  heapLo := Heap.Alloc(0);   (* the base, without advancing *)
  heapHi := heapLo
END Gc.
