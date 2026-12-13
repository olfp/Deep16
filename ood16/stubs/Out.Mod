MODULE Out;
(* Declarations only: ood16 compiles this for its symbol file, so an importing
   module can resolve Out.Char and Out.Ln with model-D sizes. The bodies here
   are empty and their generated code is never linked; the console is provided
   by OutStub.asm, which implements the same ABI by hand. *)

  PROCEDURE Char*(ch: CHAR);
  BEGIN
  END Char;

  PROCEDURE Ln*;
  BEGIN
  END Ln;

END Out.
