MODULE SdWorkflow;
(* M2 workflow on the SD FAT32 volume: create/write a file, rename it, verify
   the old name is gone and the new one keeps the bytes and size, reject a
   conflicting rename, then delete and confirm the error path. *)
  IMPORT SYSTEM, Sd, Out;
  VAR buf: ARRAY 700 OF INTEGER;
      old, new: ARRAY 16 OF CHAR;
      entry: Sd.Entry;
      init, mount, created, wrote, closed, renamed, oldFound, oldErr,
      newFound, newSize, existsErr, exists, opened, nread, closed2, bad,
      deleted, gone, goneErr, ok, i, e1, e2, e3, e4, e5, e6, e7, e8, e9,
      e10, e11, e12, e13, e14, e15: INTEGER;
BEGIN
  old[0] := "M"; old[1] := "2"; old[2] := "W"; old[3] := "O";
  old[4] := "R"; old[5] := "K"; old[6] := "."; old[7] := "T";
  old[8] := "X"; old[9] := "T"; old[10] := 0X;
  new[0] := "M"; new[1] := "2"; new[2] := "D"; new[3] := "O";
  new[4] := "N"; new[5] := "E"; new[6] := "."; new[7] := "T";
  new[8] := "X"; new[9] := "T"; new[10] := 0X;

  init := Sd.Init(e1);
  mount := Sd.Mount(e2);

  created := Sd.Open(old, Sd.OpenWrite, e3);
  FOR i := 0 TO 699 DO
    buf[i] := 65 + (i MOD 26)
  END;
  wrote := Sd.Write(created, SYSTEM.ADR(buf), 700, e4);
  closed := Sd.Close(created, e5);

  renamed := Sd.Rename(old, new, e6);
  oldFound := Sd.Find(old, entry, e7);
  oldErr := e7;

  newFound := Sd.Find(new, entry, e8);
  newSize := 0;
  IF newFound = 0 THEN newSize := entry.sizeLo END;

  (* RENAME to an existing name must fail with ErrExists. *)
  exists := Sd.Rename(new, "HELLO.TXT", e15);
  existsErr := e15;

  opened := Sd.Open(new, Sd.OpenRead, e9);
  FOR i := 0 TO 699 DO
    buf[i] := 0
  END;
  nread := Sd.Read(opened, SYSTEM.ADR(buf), 700, e10);
  closed2 := Sd.Close(opened, e11);
  bad := 0;
  FOR i := 0 TO 699 DO
    IF buf[i] # 65 + (i MOD 26) THEN bad := bad + 1 END
  END;

  deleted := Sd.Delete(new, e12);
  gone := Sd.Find(new, entry, e13);
  goneErr := e13;

  ok := 1;
  IF init # 0 THEN ok := 0 END;
  IF mount # 0 THEN ok := 0 END;
  IF created < 0 THEN ok := 0 END;
  IF wrote # 700 THEN ok := 0 END;
  IF closed # 0 THEN ok := 0 END;
  IF renamed # 0 THEN ok := 0 END;
  IF oldFound # -1 THEN ok := 0 END;
  IF oldErr # Sd.ErrNotFound THEN ok := 0 END;
  IF newFound # 0 THEN ok := 0 END;
  IF newSize # 700 THEN ok := 0 END;
  IF exists # -1 THEN ok := 0 END;
  IF existsErr # Sd.ErrExists THEN ok := 0 END;
  IF opened < 0 THEN ok := 0 END;
  IF nread # 700 THEN ok := 0 END;
  IF closed2 # 0 THEN ok := 0 END;
  IF bad # 0 THEN ok := 0 END;
  IF deleted # 0 THEN ok := 0 END;
  IF gone # -1 THEN ok := 0 END;
  IF goneErr # Sd.ErrNotFound THEN ok := 0 END;

  Out.String("m2 init="); Out.Int(init, 0);
  Out.String(" mount="); Out.Int(mount, 0);
  Out.String(" wrote="); Out.Int(wrote, 0);
  Out.String(" close="); Out.Int(closed, 0);
  Out.String(" rename="); Out.Int(renamed, 0);
  Out.String(" old="); Out.Int(oldFound, 0);
  Out.String(" oldErr="); Out.Int(oldErr, 0);
  Out.String(" new="); Out.Int(newFound, 0);
  Out.String(" newSize="); Out.Int(newSize, 0);
  Out.String(" exists="); Out.Int(exists, 0);
  Out.String(" existsErr="); Out.Int(existsErr, 0);
  Out.String(" read="); Out.Int(nread, 0);
  Out.String(" bad="); Out.Int(bad, 0);
  Out.String(" deleted="); Out.Int(deleted, 0);
  Out.String(" gone="); Out.Int(gone, 0);
  Out.String(" goneErr="); Out.Int(goneErr, 0);
  Out.String(" ok="); Out.Int(ok, 0);
  Out.Ln
END SdWorkflow.
