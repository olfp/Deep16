MODULE Heap;
(* The allocator, in Oberon, with its state where a collector can see it.

   The bump pointer is a module variable rather than a register: a register is
   scratch in this calling convention, so nothing guarantees it survives a
   call, and a collector that reads it is relying on luck. Being a variable it
   is also readable as the heap's end.

   There is still no free and no collection. *)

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

  PROCEDURE Alloc*(size: INTEGER): INTEGER;
    VAR p, prev, next, bsize: INTEGER;
  BEGIN
    IF top = 0 THEN
      top := Rt.HeapBase(); base := top
    END;
    (* first fit over what the collector released. A free block starts at its
       header, holds its length (header included) in the first cell and the next
       free block in the second, so the request - which also counts the header -
       is directly comparable. *)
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
    IF top + size > Limit THEN Rt.Fail END;
    p := top;
    top := top + size;
    RETURN p
  END Alloc;

END Heap.
