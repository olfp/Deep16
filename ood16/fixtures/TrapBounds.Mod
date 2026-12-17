MODULE TrapBounds;
(* A runtime index outside a fixed array must trap before the access. *)
  VAR a: ARRAY 4 OF INTEGER; i: INTEGER;
BEGIN
  i := 5;
  a[i] := 1
END TrapBounds.
