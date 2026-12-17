MODULE SdCopy;
(* Sd.Copy on the SD FAT32 volume: copy HELLO.TXT (5 bytes) and the
   multi-cluster BIG.BIN (1500 bytes), verify the copy, reject a missing
   source, and delete the copies. *)
  IMPORT SYSTEM, Sd, Out;
  VAR buf: ARRAY 1500 OF INTEGER;
      mount, helloCopy, helloFound, helloSize, helloOpen, helloRead, helloClose,
      bigCopy, bigFound, bigSize, bigOpen, bigRead, bigClose, bad,
      missCopy, missErr, helloDeleted, bigDeleted, gone, goneErr,
      e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11, e12, e13, e14: INTEGER;
      entry: Sd.Entry;
BEGIN
  mount := Sd.Mount(e1);

  helloCopy := Sd.Copy("HELLO.TXT", "HELLO2.TXT", e2);
  helloFound := Sd.Find("HELLO2.TXT", entry, e3);
  helloSize := 0;
  IF helloFound = 0 THEN helloSize := entry.sizeLo END;
  helloOpen := Sd.Open("HELLO2.TXT", Sd.OpenRead, e4);
  helloRead := Sd.Read(helloOpen, SYSTEM.ADR(buf), 64, e5);
  helloClose := Sd.Close(helloOpen, e6);

  bigCopy := Sd.Copy("BIG.BIN", "BIG2.BIN", e7);
  bigFound := Sd.Find("BIG2.BIN", entry, e8);
  bigSize := 0;
  IF bigFound = 0 THEN bigSize := entry.sizeLo END;
  bigOpen := Sd.Open("BIG2.BIN", Sd.OpenRead, e9);
  bigRead := Sd.Read(bigOpen, SYSTEM.ADR(buf), 1500, e10);
  bigClose := Sd.Close(bigOpen, e11);
  bad := 0;
  IF bigRead # 1500 THEN bad := 1 END;
  IF buf[0] # 65 THEN bad := bad + 1 END;
  IF buf[1499] # 65 + (1499 MOD 26) THEN bad := bad + 1 END;

  missCopy := Sd.Copy("NOPE.TXT", "NOPE2.TXT", e12);
  missErr := e12;

  helloDeleted := Sd.Delete("HELLO2.TXT", e13);
  bigDeleted := Sd.Delete("BIG2.BIN", e14);
  gone := Sd.Find("BIG2.BIN", entry, e2);
  goneErr := e2;

  Out.String("sdcopy mount="); Out.Int(mount, 0);
  Out.String(" hello="); Out.Int(helloCopy, 0);
  Out.String(" helloSize="); Out.Int(helloSize, 0);
  Out.String(" helloRead="); Out.Int(helloRead, 0);
  Out.String(" big="); Out.Int(bigCopy, 0);
  Out.String(" bigSize="); Out.Int(bigSize, 0);
  Out.String(" bigRead="); Out.Int(bigRead, 0);
  Out.String(" bad="); Out.Int(bad, 0);
  Out.String(" miss="); Out.Int(missCopy, 0);
  Out.String(" missErr="); Out.Int(missErr, 0);
  Out.String(" deleted="); Out.Int(helloDeleted + bigDeleted, 0);
  Out.String(" gone="); Out.Int(gone, 0);
  Out.String(" goneErr="); Out.Int(goneErr, 0);
  Out.Ln
END SdCopy.
