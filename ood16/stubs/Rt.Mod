MODULE Rt;
(* Declarations only: compiled for its symbol file, like Out. *)

  PROCEDURE SP*(): INTEGER;
  BEGIN
  END SP;

  (* the heap base, as the linker placed it *)
  PROCEDURE HeapBase*(): INTEGER;
  BEGIN
  END HeapBase;

  (* print a message and halt: the only trap this runtime has *)
  PROCEDURE Fail*;
  BEGIN
  END Fail;

  (* the bump pointer: the end of the live heap *)
  PROCEDURE HeapTop*(): INTEGER;
  BEGIN
  END HeapTop;

  (* one cell of the frame area, for scanning roots *)
  PROCEDURE StackGet*(off: INTEGER): INTEGER;
  BEGIN
  END StackGet;

END Rt.
