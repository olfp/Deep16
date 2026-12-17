MODULE FilesWrite;
(* Config-flash slice files: Create, WriteSlice, ReadSlice, Size, Find and
   Delete, with an application summary on the console. The source buffer is a
   full 2,048-cell slice image (the header read back from Create is kept in
   cells 0..7; cells 8..13 carry "HELLO\n" and the rest is LF padding). *)
  IMPORT SYSTEM, Files, Out;
  TYPE Name = RECORD s: ARRAY 16 OF CHAR END;
  VAR nm: Name; buf: ARRAY 2048 OF INTEGER;
      created, read1, wrote, read2, size, found, same, deleted, found2,
      bad, ok, i, e1, e2, e3, e4, e5, e6, e7, e8: INTEGER;
BEGIN
  nm.s[0] := "W"; nm.s[1] := "R"; nm.s[2] := "T"; nm.s[3] := "1";
  nm.s[4] := "."; nm.s[5] := "T"; nm.s[6] := "X"; nm.s[7] := "T"; nm.s[8] := 0X;
  created := Files.Create(SYSTEM.ADR(nm.s), Files.Text, e1);
  read1 := Files.ReadSlice(created, SYSTEM.ADR(buf), e2);

  i := 8;
  WHILE i < 2048 DO
    buf[i] := 10;
    INC(i)
  END;
  buf[8] := 72;   (* H *)
  buf[9] := 69;   (* E *)
  buf[10] := 76;  (* L *)
  buf[11] := 76;  (* L *)
  buf[12] := 79;  (* O *)
  buf[13] := 10;  (* LF *)

  wrote := Files.WriteSlice(created, SYSTEM.ADR(buf), 2048, e3);

  i := 8;
  WHILE i < 2048 DO
    buf[i] := 0;
    INC(i)
  END;
  read2 := Files.ReadSlice(created, SYSTEM.ADR(buf), e4);
  bad := 0;
  IF buf[8] # 72 THEN bad := bad + 1 END;
  IF buf[9] # 69 THEN bad := bad + 1 END;
  IF buf[10] # 76 THEN bad := bad + 1 END;
  IF buf[11] # 76 THEN bad := bad + 1 END;
  IF buf[12] # 79 THEN bad := bad + 1 END;
  IF buf[13] # 10 THEN bad := bad + 1 END;

  size := Files.Size(created, e5);
  found := Files.Find(SYSTEM.ADR(nm.s), e6);
  same := 0;
  IF found = created THEN same := 1 END;
  deleted := Files.Delete(SYSTEM.ADR(nm.s), e7);
  found2 := Files.Find(SYSTEM.ADR(nm.s), e8);

  ok := 1;
  IF read1 # 0 THEN ok := 0 END;
  IF wrote # 2048 THEN ok := 0 END;
  IF read2 # 0 THEN ok := 0 END;
  IF bad # 0 THEN ok := 0 END;
  IF size # 5 THEN ok := 0 END;
  IF same # 1 THEN ok := 0 END;
  IF deleted # 0 THEN ok := 0 END;
  IF found2 # -1 THEN ok := 0 END;
  IF e8 # 2 THEN ok := 0 END;

  Out.String("files create="); Out.Int(created, 0);
  Out.String(" wrote="); Out.Int(wrote, 0);
  Out.String(" size="); Out.Int(size, 0);
  Out.String(" bad="); Out.Int(bad, 0);
  Out.String(" found="); Out.Int(same, 0);
  Out.String(" deleted="); Out.Int(deleted, 0);
  Out.String(" gone="); Out.Int(found2, 0);
  Out.String(" goneErr="); Out.Int(e8, 0);
  Out.String(" ok="); Out.Int(ok, 0);
  Out.Ln
END FilesWrite.
