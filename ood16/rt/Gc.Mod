MODULE Gc;
(* Mark and sweep over the DS heap.

   Roots are the frame area (SP upward) and the statics (0x2000 up to the heap
   base). An object's header holds its descriptor; the descriptor's bitmap says
   which cells are pointers. The heap end is HeapCore.Top, a variable.

   Everything here is deliberately split into small procedures: a conditional
   branch reaches only 255 words, and a single-procedure collector overflowed
   that by the time it had a sweep (§28). HeapCore is imported directly so the
   Heap wrapper can call Collect without a module import cycle. *)

  IMPORT SYSTEM, Rt, HeapCore;

  CONST
    DataLo = 2000H;    (* the linker's first module data base *)
    StackTop = 1800H;  (* where the frame area starts, clear of the code *)
    MarkBit = 4000H;   (* bit 14: free in every descriptor address *)
    DescBits = 2;      (* descriptor words: [size, base descriptor, bitmap...] *)

  VAR
    heapLo, heapHi: INTEGER;
    marked, markedCells, collections: INTEGER;
    runP, runLen: INTEGER;
    inList: BOOLEAN;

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
      w := MemAt(d + DescBits + (k DIV 16));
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
    markedCells := markedCells + MemAt(h) + 1;   (* object cells + header *)
    MarkChildren(p, h, MemAt(h))
  END Mark;

  (* One block: clear a live mark, or chain an unreachable block. A free block
     is an ordinary object with a zero header, its size in the first cell and
     the next free block in the second. *)
  (* One block. `len` counts the header cell. Whether a block gets chained is
     left to Sweep, which can see its neighbours. *)
  PROCEDURE SweepOne(p: INTEGER; VAR len: INTEGER; VAR isFree: BOOLEAN);
    VAR d: INTEGER;
  BEGIN
    d := MemAt(p);
    IF d = 0 THEN
      len := MemAt(p + 1);
      isFree := TRUE
    ELSIF d >= MarkBit THEN
      MemPut(p, d - MarkBit);
      len := MemAt(d - MarkBit) + 1;
      isFree := FALSE
    ELSE
      len := MemAt(d) + 1;
      MemPut(p, 0);
      isFree := TRUE
    END
  END SweepOne;

  (* Merge bookkeeping lives in module variables so the loop body that uses it
     stays short: a conditional branch reaches 255 words, and this loop's body
     was 272 before the split (§31). *)
  PROCEDURE Extend(p, len: INTEGER; isFree: BOOLEAN; VAR list: INTEGER);
  BEGIN
    IF isFree THEN
      IF runLen = 0 THEN runP := p END;
      runLen := runLen + len;
      IF ~inList THEN
        IF runLen >= 3 THEN
          MemPut(runP + 2, list);
          list := runP;
          inList := TRUE
        END
      END
    ELSE
      IF inList THEN MemPut(runP + 1, runLen) END;
      runLen := 0; inList := FALSE
    END
  END Extend;

  (* Walk once, merging runs of adjacent free blocks. Without this a long-lived
     program fills the heap with single-object holes that no larger request can
     ever use. *)
  PROCEDURE Sweep;
    VAR p, len, list: INTEGER; isFree: BOOLEAN;
  BEGIN
    list := 0; p := heapLo; runLen := 0; inList := FALSE;
    WHILE p < heapHi DO
      SweepOne(p, len, isFree);
      Extend(p, len, isFree, list);
      p := p + len
    END;
    IF inList THEN MemPut(runP + 1, runLen) END;
    HeapCore.SetFree(list)
  END Sweep;

  PROCEDURE Marked*(): INTEGER;
  BEGIN RETURN marked
  END Marked;

  (* Live cells include each object's header, so it can be compared with
     Heap.FreeCells() and Heap.Top() - Heap.Base(). *)
  PROCEDURE LiveCells*(): INTEGER;
  BEGIN RETURN markedCells
  END LiveCells;

  (* How many collections have run, manual or automatic. *)
  PROCEDURE Collections*(): INTEGER;
  BEGIN RETURN collections
  END Collections;

  PROCEDURE Collect*;
    VAR i: INTEGER;
  BEGIN
    marked := 0; markedCells := 0;
    heapHi := HeapCore.Top();
    (* roots: the frame area... *)
    i := Rt.SP();
    WHILE i < StackTop DO Mark(Rt.StackGet(i)); INC(i) END;
    (* ...and the statics, which is where a module-level pointer lives *)
    i := DataLo;
    WHILE i < heapLo DO Mark(MemAt(i)); INC(i) END;
    Sweep;
    INC(collections)
  END Collect;

BEGIN
  heapLo := HeapCore.Alloc(0);
  heapHi := heapLo
END Gc.
