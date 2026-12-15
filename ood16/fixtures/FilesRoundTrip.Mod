MODULE FilesRoundTrip;
  IMPORT SYSTEM, Files;
  TYPE Name = RECORD s: ARRAY 16 OF CHAR END;
  VAR nm: Name; buf: ARRAY 2048 OF INTEGER;
      created, size, read, deleted, again, e1, e2, e3: INTEGER;
BEGIN
  nm.s[0] := "N"; nm.s[1] := "E"; nm.s[2] := "W"; nm.s[3] := "F"; nm.s[4] := 0X;
  created := Files.Create(SYSTEM.ADR(nm.s), 3, e1);
  size := Files.Size(created, e2);
  read := Files.ReadSlice(created, SYSTEM.ADR(buf), e3);
  deleted := Files.Delete(SYSTEM.ADR(nm.s), e1);
  again := Files.Delete(SYSTEM.ADR(nm.s), e2)
END FilesRoundTrip.
