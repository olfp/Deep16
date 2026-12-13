MODULE Rt;
(* Declarations only: compiled for its symbol file, like Out. *)

  PROCEDURE SP*(): INTEGER;
  BEGIN
  END SP;

  (* the bump pointer: the end of the live heap *)
  PROCEDURE HeapTop*(): INTEGER;
  BEGIN
  END HeapTop;

  (* one cell of the frame area, for scanning roots *)
  PROCEDURE StackGet*(off: INTEGER): INTEGER;
  BEGIN
  END StackGet;

END Rt.
