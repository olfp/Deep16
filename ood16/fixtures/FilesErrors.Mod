MODULE FilesErrors;
(* BF Files error paths: missing delete/find, invalid slice size, and an
   oversized WriteSlice count. *)
  IMPORT SYSTEM, Files, Out;
  TYPE Name = RECORD s: ARRAY 16 OF CHAR END;
  VAR nm: Name; buf: ARRAY 8 OF INTEGER;
      del, size, find, write, e1, e2, e3, e4, ok: INTEGER;
BEGIN
  nm.s[0] := "N"; nm.s[1] := "O"; nm.s[2] := "P"; nm.s[3] := "E";
  nm.s[4] := "."; nm.s[5] := "T"; nm.s[6] := "X"; nm.s[7] := "T"; nm.s[8] := 0X;
  buf[0] := 0;
  del := Files.Delete(SYSTEM.ADR(nm.s), e1);
  size := Files.Size(9999, e2);
  find := Files.Find(SYSTEM.ADR(nm.s), e3);
  write := Files.WriteSlice(1, SYSTEM.ADR(buf), 2049, e4);
  ok := 1;
  IF del # -1 THEN ok := 0 END;
  IF e1 # 8 THEN ok := 0 END;
  IF size # -1 THEN ok := 0 END;
  IF e2 # 6 THEN ok := 0 END;
  IF find # -1 THEN ok := 0 END;
  IF e3 # 2 THEN ok := 0 END;
  IF write # -1 THEN ok := 0 END;
  IF e4 # 6 THEN ok := 0 END;
  Out.String("filerr del="); Out.Int(del, 0);
  Out.String(" delErr="); Out.Int(e1, 0);
  Out.String(" size="); Out.Int(size, 0);
  Out.String(" sizeErr="); Out.Int(e2, 0);
  Out.String(" find="); Out.Int(find, 0);
  Out.String(" findErr="); Out.Int(e3, 0);
  Out.String(" write="); Out.Int(write, 0);
  Out.String(" writeErr="); Out.Int(e4, 0);
  Out.String(" ok="); Out.Int(ok, 0);
  Out.Ln
END FilesErrors.
