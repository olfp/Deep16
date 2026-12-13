MODULE Gc;
(* Mark and sweep over the DS heap.

   Roots are the frame area (SP upward) and the statics (0x2000 up to the heap
   base). An object's header holds its descriptor; the descriptor's bitmap says
   which cells are pointers. The heap end is Heap.Top, a variable.

   Everything here is deliberately split into small procedures: a conditional
   branch reaches only 255 words, and a single-procedure collector overflowed
   that by the time it had a sweep (§28). *)

  IMPORT SYSTEM, Rt, Heap;

  CONST
    DataLo = 2000H;    (* the linker's first module data base *)
    StackTop = 1800H;  (* where the frame area starts, clear of the code *)
    MarkBit = 4000H;   (* bit 14: free in every descriptor address *)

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

  PROCEDURE^ Mark(p: INTEGER);

  PROCEDURE MarkChildren(p, d, size: INTEGER);
    VAR k, w: INTEGER;
  BEGIN
    k := 0;
    WHILE k < size DO
      w := MemAt(d + 1 + (k DIV 16));
      IF BitSet(w, k - (k DIV 16) * 16) THEN Mark(MemAt(p + k)) END;
      INC(k)
    END
  END MarkChildren;

  PROCEDURE Mark(p: INTEGER);
    VAR h: INTEGER;
  BEGIN
    IF p < heapLo THEN RETURN END;
    IF p >= heapHi THEN RETURN END;
    h := MemAt(p - 1);
    (* A header holds a descriptor address and the mark is bit 14 of it. Bit 0
       is not usable: descriptors are not aligned, so 0x2003 is an ordinary
       descriptor address. *)
    IF h >= MarkBit THEN RETURN END;
    IF h < DataLo THEN RETURN END;
    IF h >= heapLo THEN RETURN END;
    MemPut(p - 1, h + MarkBit);
    INC(marked);
    MarkChildren(p, h, MemAt(h))
  END Mark;

  (* One block: clear a live mark, or chain an unreachable block. A free block
     is an ordinary object with a zero header, its size in the first cell and
     the next free block in the second. *)
  (* One block. `len` counts the header cell as well, because that is what
     Heap.Alloc is asked for. A free block is an object with a zero header, its
     length in the first cell and the next free block in the second, so blocks
     of fewer than three cells cannot be chained and are dropped. *)
  PROCEDURE SweepOne(p: INTEGER; VAR len, list: INTEGER);
    VAR d: INTEGER;
  BEGIN
    d := MemAt(p);
    IF d = 0 THEN
      len := MemAt(p + 1)
    ELSIF d >= MarkBit THEN
      MemPut(p, d - MarkBit);
      len := MemAt(d - MarkBit) + 1
    ELSE
      len := MemAt(d) + 1;
      IF len >= 3 THEN
        MemPut(p + 1, len);
        MemPut(p + 2, list);
        MemPut(p, 0);
        list := p
      ELSE
        MemPut(p, 0)
      END
    END
  END SweepOne;

  PROCEDURE Sweep;
    VAR p, len, list: INTEGER;
  BEGIN
    list := 0; p := heapLo;
    WHILE p < heapHi DO
      SweepOne(p, len, list);
      p := p + len
    END;
    Heap.SetFree(list)
  END Sweep;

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
    Sweep
  END Collect;

BEGIN
  heapLo := Heap.Alloc(0);
  heapHi := heapLo
END Gc.
