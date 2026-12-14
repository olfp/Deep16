MODULE Bdos;
(* Declarations only: the body is BdosStub.asm. A far call into the CS=0x4000
   chapter, on the calling convention documented in tests/bdos.test.js. *)

  (* R0 comes back as the function result; R1, which several calls use as a
     second result, comes back through `r1`. *)
  PROCEDURE Call*(fn, arg: INTEGER; VAR r1: INTEGER): INTEGER;
  BEGIN
  END Call;

  (* The file and graphics calls use R4 as a third input: type for fcreate,
     destination for read-slice, value for gfx-write. *)
  PROCEDURE Call4*(fn, arg, r4: INTEGER; VAR r1: INTEGER): INTEGER;
  BEGIN
  END Call4;

END Bdos.
