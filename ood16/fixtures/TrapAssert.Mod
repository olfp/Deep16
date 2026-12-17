MODULE TrapAssert;
(* A failed ASSERT raises the trap path instead of falling through. *)
  VAR x: INTEGER;
BEGIN
  x := 1;
  ASSERT(x = 2, 20);
  x := 9
END TrapAssert.
