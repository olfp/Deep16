MODULE M2Test;
(* M2 target-library smoke test, shipped as M2TEST.EXE in the IF volume.
   Uses Out over BIOS, Strings, and the config-flash slice Files API. *)
  IMPORT SYSTEM, Strings, Files, Out;
  TYPE Name = RECORD s: ARRAY 16 OF CHAR END;
  VAR nm: Name; buf: ARRAY 2048 OF INTEGER;
      a, b: ARRAY 32 OF CHAR;
      i, len, pos, strOk, fileOk, ok: INTEGER;
      created, read1, wrote, read2, size, found, deleted, found2,
      e1, e2, e3, e4, e5, e6, e7, e8: INTEGER;
BEGIN
  a[0] := "H"; a[1] := "E"; a[2] := "L"; a[3] := "L"; a[4] := "O"; a[5] := 0X;
  b[0] := "L"; b[1] := "O"; b[2] := 0X;
  len := Strings.Length(SYSTEM.ADR(a));
  pos := Strings.Pos(SYSTEM.ADR(b), SYSTEM.ADR(a));
  strOk := 0;
  IF len = 5 THEN
    IF pos = 3 THEN strOk := 1 END
  END;

  nm.s[0] := "M"; nm.s[1] := "2"; nm.s[2] := "T"; nm.s[3] := "E";
  nm.s[4] := "S"; nm.s[5] := "T"; nm.s[6] := "."; nm.s[7] := "T";
  nm.s[8] := "X"; nm.s[9] := "T"; nm.s[10] := 0X;

  created := Files.Create(SYSTEM.ADR(nm.s), Files.Text, e1);
  read1 := Files.ReadSlice(created, SYSTEM.ADR(buf), e2);
  i := 8;
  WHILE i < 2048 DO
    buf[i] := 10;
    INC(i)
  END;
  buf[8] := 72; buf[9] := 69; buf[10] := 76; buf[11] := 76;
  buf[12] := 79; buf[13] := 10;
  wrote := Files.WriteSlice(created, SYSTEM.ADR(buf), 2048, e3);
  i := 8;
  WHILE i < 2048 DO
    buf[i] := 0;
    INC(i)
  END;
  read2 := Files.ReadSlice(created, SYSTEM.ADR(buf), e4);
  size := Files.Size(created, e5);
  found := Files.Find(SYSTEM.ADR(nm.s), e6);
  deleted := Files.Delete(SYSTEM.ADR(nm.s), e7);
  found2 := Files.Find(SYSTEM.ADR(nm.s), e8);

  fileOk := 1;
  IF read1 # 0 THEN fileOk := 0 END;
  IF wrote # 2048 THEN fileOk := 0 END;
  IF read2 # 0 THEN fileOk := 0 END;
  IF buf[8] # 72 THEN fileOk := 0 END;
  IF buf[12] # 79 THEN fileOk := 0 END;
  IF size # 5 THEN fileOk := 0 END;
  IF found # created THEN fileOk := 0 END;
  IF deleted # 0 THEN fileOk := 0 END;
  IF found2 # -1 THEN fileOk := 0 END;
  IF e8 # 2 THEN fileOk := 0 END;

  ok := 1;
  IF strOk # 1 THEN ok := 0 END;
  IF fileOk # 1 THEN ok := 0 END;

  Out.String("M2TEST str="); Out.Int(strOk, 0);
  Out.String(" files="); Out.Int(fileOk, 0);
  Out.String(" size="); Out.Int(size, 0);
  Out.String(" gone="); Out.Int(found2, 0);
  Out.String(" ok="); Out.Int(ok, 0);
  Out.Ln
END M2Test.
