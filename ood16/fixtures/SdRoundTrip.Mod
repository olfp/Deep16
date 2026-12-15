MODULE SdRoundTrip;
  IMPORT SYSTEM, Sd, Out;
  VAR buf: ARRAY 700 OF INTEGER;
      entry: Sd.Entry;
      i, init, mount, helloFound, helloOpen, helloRead, helloClose,
      helloOk, sizeOk, created, wrote, writeClose, reopened, readBack,
      readClose, bad, newFound, newSizeOk, deleted, gone, goneErr,
      removed, removedErr, media, rootCount, nextProbe,
      e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11, e12, e13, e14,
      e15, e16, e17, e18: INTEGER;
BEGIN
  init := Sd.Init(e1);
  mount := Sd.Mount(e2);

  rootCount := 0;
  nextProbe := Sd.Next(entry, e18);
  WHILE nextProbe = 0 DO
    INC(rootCount);
    nextProbe := Sd.Next(entry, e18)
  END;

  helloFound := Sd.Find("HELLO.TXT", entry, e3);
  helloOk := 1;
  sizeOk := 0;
  IF helloFound = 0 THEN
    IF entry.sizeLo = 5 THEN sizeOk := 1 END
  END;

  helloOpen := Sd.Open("HELLO.TXT", Sd.OpenRead, e4);
  helloRead := Sd.Read(helloOpen, SYSTEM.ADR(buf), 64, e5);
  helloClose := Sd.Close(helloOpen, e6);
  IF helloRead # 5 THEN helloOk := 0 END;
  IF buf[0] # 72 THEN helloOk := 0 END;
  IF buf[1] # 69 THEN helloOk := 0 END;
  IF buf[2] # 76 THEN helloOk := 0 END;
  IF buf[3] # 76 THEN helloOk := 0 END;
  IF buf[4] # 79 THEN helloOk := 0 END;

  created := Sd.Open("OOD16.TXT", Sd.OpenWrite, e7);
  FOR i := 0 TO 699 DO
    buf[i] := 48 + (i MOD 10)
  END;
  wrote := Sd.Write(created, SYSTEM.ADR(buf), 700, e8);
  writeClose := Sd.Close(created, e9);

  reopened := Sd.Open("OOD16.TXT", Sd.OpenRead, e10);
  readBack := Sd.Read(reopened, SYSTEM.ADR(buf), 700, e11);
  readClose := Sd.Close(reopened, e12);
  bad := 0;
  FOR i := 0 TO 699 DO
    IF buf[i] # 48 + (i MOD 10) THEN bad := bad + 1 END
  END;

  newFound := Sd.Find("OOD16.TXT", entry, e13);
  newSizeOk := 0;
  IF newFound = 0 THEN
    IF entry.sizeLo = 700 THEN
      IF entry.sizeHi = 0 THEN newSizeOk := 1 END
    END
  END;

  deleted := Sd.Delete("OOD16.TXT", e14);
  gone := Sd.Open("OOD16.TXT", Sd.OpenRead, e15);
  goneErr := e15;
  removed := Sd.Find("OOD16.TXT", entry, e16);
  removedErr := e16;
  media := Sd.MediaCheck(e17);

  Out.String("sd init="); Out.Int(init, 0);
  Out.String(" mount="); Out.Int(mount, 0);
  Out.String(" root="); Out.Int(rootCount, 0);
  Out.String(" next="); Out.Int(nextProbe, 0);
  Out.String(" hello="); Out.Int(helloOk, 0);
  Out.String(" size="); Out.Int(sizeOk, 0);
  Out.String(" open="); Out.Int(helloOpen, 0);
  Out.String(" read="); Out.Int(helloRead, 0);
  Out.String(" close="); Out.Int(helloClose, 0);
  Out.String(" create="); Out.Int(created, 0);
  Out.String(" wrote="); Out.Int(wrote, 0);
  Out.String(" writeClose="); Out.Int(writeClose, 0);
  Out.String(" reopened="); Out.Int(reopened, 0);
  Out.String(" readBack="); Out.Int(readBack, 0);
  Out.String(" readClose="); Out.Int(readClose, 0);
  Out.String(" bad="); Out.Int(bad, 0);
  Out.String(" newFound="); Out.Int(newFound, 0);
  Out.String(" newSize="); Out.Int(newSizeOk, 0);
  Out.String(" deleted="); Out.Int(deleted, 0);
  Out.String(" gone="); Out.Int(gone, 0);
  Out.String(" goneErr="); Out.Int(goneErr, 0);
  Out.String(" removed="); Out.Int(removed, 0);
  Out.String(" removedErr="); Out.Int(removedErr, 0);
  Out.String(" media="); Out.Int(media, 0);
  Out.Ln
END SdRoundTrip.
