MODULE Files;
(* BDOS slice-file services, wrapped in Oberon.

   Names are DS offsets of NUL-terminated strings (a CHAR array, say); slices
   are flash slice numbers. Each call also returns BDOS's R1 through `r1`,
   which several of the file functions use for the error code. *)

  IMPORT Bdos, SYSTEM;

  CONST
    Text* = 3;
    Binary* = 4;

    (* BDOS 7 reads the cell count from the caller's DS:0x2FB8. WriteSlice
       saves and restores it around the call. *)
    BdCount = 02FB8H;

  (* 2 lookup: R1 = name -> R0 = first slice, or 0xFFFF with r1 = 2 *)
  PROCEDURE Find*(name: INTEGER; VAR r1: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(2, name, r1)
  END Find;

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

  (* 7 fwrite: R1 = slice, R4 = source in DS, cells = count (0 means 2048).
     The source is a raw slice image: cells 0..7 are the slice header. *)
  PROCEDURE WriteSlice*(slice, src, cells: INTEGER; VAR r1: INTEGER): INTEGER;
    VAR old, res: INTEGER;
  BEGIN
    SYSTEM.GET(BdCount, old);
    SYSTEM.PUT(BdCount, cells);
    res := Bdos.Call4(7, slice, src, r1);
    SYSTEM.PUT(BdCount, old);
    RETURN res
  END WriteSlice;

END Files.
