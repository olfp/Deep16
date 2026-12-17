MODULE HeapCore;
(* Allocator state and operations, with no dependency on the collector.

   Heap (the public module) wraps this with the automatic collection trigger;
   Gc imports this module directly so the collector and allocator do not form
   an import cycle. A free block starts at its header, holds its length (header
   included) in the first cell and the next free block in the second. *)

  IMPORT SYSTEM, Rt;

  CONST
    (* 0x7F00, not 0xF000: the bump pointer is a 16-bit signed INTEGER, so it
       wraps negative past 0x7FFF and a larger constant compares as a LONGINT
       that a wrapped value is still "below". A 32-bit top would lift this. *)
    Limit = 7F00H;

  VAR
    top, free, base: INTEGER;

  (* 0 until the first allocation: the heap base is link-time data, so it is
     taken from the runtime on demand instead of relying on module init order *)
  PROCEDURE MemAt(a: INTEGER): INTEGER;
    VAR v: INTEGER;
  BEGIN SYSTEM.GET(a, v); RETURN v
  END MemAt;

  PROCEDURE MemPut(a, v: INTEGER);
  BEGIN SYSTEM.PUT(a, v)
  END MemPut;

  PROCEDURE Base*(): INTEGER;
  BEGIN
    IF base = 0 THEN base := Rt.HeapBase() END;
    RETURN base
  END Base;

  PROCEDURE Top*(): INTEGER;
  BEGIN RETURN top
  END Top;

  (* Total cells in the free list, headers included. Walked on demand so the
     allocator has no second counter that can drift from the list itself. *)
  PROCEDURE FreeCells*(): INTEGER;
    VAR p, n: INTEGER;
  BEGIN
    n := 0; p := free;
    WHILE p # 0 DO
      n := n + MemAt(p + 1);
      p := MemAt(p + 2)
    END;
    RETURN n
  END FreeCells;

  PROCEDURE SetFree*(p: INTEGER);
  BEGIN free := p
  END SetFree;

  (* One attempt: first fit over the collector's free list, else bump.
     Returns 0 when the request cannot fit, so the Heap wrapper can collect
     and retry. Zero is never a valid block address: the heap starts at
     0x2000 or above. *)
  PROCEDURE Alloc*(size: INTEGER): INTEGER;
    VAR p, prev, next, bsize: INTEGER;
  BEGIN
    IF top = 0 THEN
      top := Rt.HeapBase(); base := top
    END;
    IF size < 0 THEN RETURN 0 END;
    prev := 0; p := free;
    WHILE p # 0 DO
      bsize := MemAt(p + 1);
      IF bsize >= size THEN
        next := MemAt(p + 2);
        IF prev = 0 THEN free := next ELSE MemPut(prev + 2, next) END;
        (* split off the remainder, so a large block serves small requests
           instead of being spent whole on the first one *)
        IF bsize - size >= 3 THEN
          MemPut(p + size, 0);
          MemPut(p + size + 1, bsize - size);
          MemPut(p + size + 2, free);
          free := p + size
        END;
        RETURN p
      END;
      prev := p; p := MemAt(p + 2)
    END;
    IF size > Limit - top THEN RETURN 0 END;
    p := top;
    top := top + size;
    RETURN p
  END Alloc;

END HeapCore.
