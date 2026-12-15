MODULE IfRoundTrip;
  IMPORT SYSTEM, Sd, Out;
  VAR buf: ARRAY 1500 OF INTEGER;
      entry: Sd.Entry;
      i, mount, dev, rootCount, nextProbe, helloFound, helloOpen,
      helloRead, helloClose, helloOk, sizeOk, created, wrote, writeClose,
      remount, reopened, readBack, readClose, bad, newFound, newSizeOk,
      deleted, gone, goneErr, removed, removedErr,
      e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11, e12, e13, e14,
      e15, e16, e17: INTEGER;
BEGIN
  mount := Sd.MountDev(Sd.DeviceIf, e1);
  dev := Sd.Device(e2);

  rootCount := 0;
  nextProbe := Sd.Next(entry, e3);
  WHILE nextProbe = 0 DO
    INC(rootCount);
    nextProbe := Sd.Next(entry, e3)
  END;

  helloFound := Sd.Find("HELLO.TXT", entry, e4);
  sizeOk := 0;
  IF helloFound = 0 THEN
    IF entry.sizeLo = 9 THEN sizeOk := 1 END
  END;

  helloOpen := Sd.Open("HELLO.TXT", Sd.OpenRead, e5);
  helloRead := Sd.Read(helloOpen, SYSTEM.ADR(buf), 64, e6);
  helloClose := Sd.Close(helloOpen, e7);
  helloOk := 1;
  IF helloRead # 9 THEN helloOk := 0 END;
  IF buf[0] # 104 THEN helloOk := 0 END;
  IF buf[1] # 101 THEN helloOk := 0 END;
  IF buf[2] # 108 THEN helloOk := 0 END;
  IF buf[3] # 108 THEN helloOk := 0 END;
  IF buf[4] # 111 THEN helloOk := 0 END;
  IF buf[5] # 32 THEN helloOk := 0 END;
  IF buf[6] # 105 THEN helloOk := 0 END;
  IF buf[7] # 102 THEN helloOk := 0 END;
  IF buf[8] # 10 THEN helloOk := 0 END;

  created := Sd.Open("OOD16.TXT", Sd.OpenWrite, e8);
  FOR i := 0 TO 1499 DO
    buf[i] := 48 + (i MOD 10)
  END;
  wrote := Sd.Write(created, SYSTEM.ADR(buf), 1500, e9);
  writeClose := Sd.Close(created, e10);

  remount := Sd.MountDev(Sd.DeviceIf, e11);
  reopened := Sd.Open("OOD16.TXT", Sd.OpenRead, e12);
  readBack := Sd.Read(reopened, SYSTEM.ADR(buf), 1500, e13);
  readClose := Sd.Close(reopened, e14);
  bad := 0;
  FOR i := 0 TO 1499 DO
    IF buf[i] # 48 + (i MOD 10) THEN bad := bad + 1 END
  END;

  newFound := Sd.Find("OOD16.TXT", entry, e15);
  newSizeOk := 0;
  IF newFound = 0 THEN
    IF entry.sizeLo = 1500 THEN
      IF entry.sizeHi = 0 THEN newSizeOk := 1 END
    END
  END;

  deleted := Sd.Delete("OOD16.TXT", e16);
  gone := Sd.Open("OOD16.TXT", Sd.OpenRead, e17);
  goneErr := e17;
  removed := Sd.Find("OOD16.TXT", entry, e1);
  removedErr := e1;

  Out.String("if mount="); Out.Int(mount, 0);
  Out.String(" dev="); Out.Int(dev, 0);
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
  Out.String(" remount="); Out.Int(remount, 0);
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
  Out.Ln
END IfRoundTrip.
