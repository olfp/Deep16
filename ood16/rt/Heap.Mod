MODULE Heap;
(* The allocator, in Oberon, with its state where a collector can see it.

   The bump pointer is a module variable rather than a register: a register is
   scratch in this calling convention, so nothing guarantees it survives a
   call, and a collector that reads it is relying on luck. Being a variable it
   is also readable as the heap's end.

   There is still no free and no collection. *)

  IMPORT Rt;

  CONST
    (* 0x7F00, not 0xF000: the bump pointer is a 16-bit signed INTEGER, so it
       wraps negative past 0x7FFF and a larger constant compares as a LONGINT
       that a wrapped value is still "below". A 32-bit top would lift this. *)
    Limit = 7F00H;

  VAR
    top: INTEGER;

  (* 0 until the first allocation: the heap base is link-time data, so it is
     taken from the runtime on demand instead of relying on module init order *)
  PROCEDURE Top*(): INTEGER;
  BEGIN RETURN top
  END Top;

  PROCEDURE Alloc*(size: INTEGER): INTEGER;
    VAR p: INTEGER;
  BEGIN
    IF top = 0 THEN top := Rt.HeapBase() END;
    p := top;
    top := top + size;
    IF top > Limit THEN Rt.Fail END;
    RETURN p
  END Alloc;

END Heap.
