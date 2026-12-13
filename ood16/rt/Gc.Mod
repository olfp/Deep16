MODULE Gc;
(* Mark phase over the DS heap.

   Roots are the frame area (SP upward) and the statics (0x2000 up to the heap
   base). Objects are found through the header NEW writes in front of each one,
   which holds its descriptor; the descriptor's bitmap says which cells are
   pointers. The heap's end is read from Heap.Top, a variable, not a register.

   No sweep: nothing frees yet, so marking has nothing to reclaim. *)

  IMPORT SYSTEM, Rt, Heap;

  CONST
    DataLo = 2000H;    (* the linker's first module data base *)
    StackTop = 1800H;  (* where the frame area starts, clear of the code *)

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
    (* A header holds a descriptor address, and the mark is bit 15 of it. The
       low bit is not usable: descriptors are not aligned, so 0x2003 is an
       ordinary descriptor address and every object would look pre-marked. *)
    IF h >= 4000H THEN RETURN END;                (* already marked *)
    (* a descriptor lives in the data area just below the heap; anything else
       means p was not an object *)
    IF h < DataLo THEN RETURN END;
    IF h >= heapLo THEN RETURN END;
    MemPut(p - 1, h + 4000H);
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

  (* The heap is a contiguous run of [header][object] pairs, so a linear walk
     clears what the mark set. It is also the skeleton a sweep will use. *)
  PROCEDURE Clear;
    VAR p, d, size: INTEGER;
  BEGIN
    p := heapLo;
    WHILE p < heapHi DO
      d := MemAt(p);
      IF d >= 4000H THEN MemPut(p, d - 4000H) END;   (* clear the mark *)
      size := MemAt(d - (d DIV 4000H) * 4000H);
      p := p + 1 + size
    END
  END Clear;

  PROCEDURE Marked*(): INTEGER;
  BEGIN RETURN marked
  END Marked;

  PROCEDURE Collect*;
    VAR i: INTEGER;
  BEGIN
    marked := 0;
    heapHi := Heap.Top();
    (* roots: the frame area... *)
    i := Rt.SP();
    WHILE i < StackTop DO Mark(Rt.StackGet(i)); INC(i) END;
    (* ...and the statics, which is where a module-level pointer lives *)
    i := DataLo;
    WHILE i < heapLo DO Mark(MemAt(i)); INC(i) END;
    Clear
  END Collect;

BEGIN
  heapLo := Heap.Alloc(0);   (* the base, without advancing *)
  heapHi := heapLo
END Gc.
