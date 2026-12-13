MODULE Rt;
(* Declarations only: compiled for its symbol file, like Out. *)

  PROCEDURE SP*(): INTEGER;
  BEGIN
  END SP;

  (* one cell of the stack segment, for scanning roots *)
  PROCEDURE StackGet*(off: INTEGER): INTEGER;
  BEGIN
  END StackGet;

END Rt.
