MODULE Files;
(* BDOS file services, wrapped in Oberon.

   Names are DS offsets of NUL-terminated strings (a CHAR array, say); slices
   are flash slice numbers. Each call also returns BDOS's R1 through `r1`,
   which several of the file functions use for the error code. *)

  IMPORT Bdos;

  (* 29 fsize: R1 = slice -> R0 = payload length *)
  PROCEDURE Size*(slice: INTEGER; VAR r1: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(29, slice, r1)
  END Size;

  (* 28 fdelete: R1 = name -> R0 = 0 or the error code *)
  PROCEDURE Delete*(name: INTEGER; VAR r1: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(28, name, r1)
  END Delete;

  (* 27 fcreate: R1 = name, R4 = type -> R0 = new slice or 0xFFFF *)
  PROCEDURE Create*(name, typ: INTEGER; VAR r1: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call4(27, name, typ, r1)
  END Create;

  (* 11 read-slice: R1 = slice, R4 = destination in DS -> R0 = 0 *)
  PROCEDURE ReadSlice*(slice, dest: INTEGER; VAR r1: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call4(11, slice, dest, r1)
  END ReadSlice;

END Files.
