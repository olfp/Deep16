MODULE Bios;
(* Declarations only: the body is BiosStub.asm.

   The BIOS chapter is entered with SWI, function number in R0 and arguments
   in R1..R3 (the caller's banked registers). Function 2 writes one character
   from R1 to the console. *)

  PROCEDURE PutChar*(ch: CHAR);
  BEGIN
  END PutChar;

END Bios.
