MODULE Source;
(* Load a .Mod text file from the internal FAT12 volume into a packed two-
   characters-per-cell buffer.  The M4 compiler reads the same IF: files Ted
   edits.  The buffer stays private: OPV16 does not relocate imported
   variables, so other modules reach it through CharAt/Length. *)

  IMPORT SYSTEM, Sd;

  CONST
    MaxSrc = 30720;
    MaxWords = MaxSrc DIV 2;

  VAR
    buf: ARRAY MaxWords OF INTEGER;
    tmp: ARRAY 512 OF CHAR;
    len: INTEGER;

  PROCEDURE Length*(): INTEGER;
  BEGIN
    RETURN len
  END Length;

  PROCEDURE CharAt*(i: INTEGER): CHAR;
    VAR w, p: INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < len THEN
        p := i DIV 2;
        w := buf[p];
        IF i - p * 2 = 0 THEN
          RETURN SYSTEM.VAL(CHAR, w - (w DIV 256) * 256)
        ELSE
          RETURN SYSTEM.VAL(CHAR, w DIV 256)
        END
      END
    END;
    RETURN 0X
  END CharAt;

  PROCEDURE Load*(name: ARRAY OF CHAR): INTEGER;
    VAR
      err, mount, handle, n, total, chunk, i, idx: INTEGER;
      ok: BOOLEAN;
  BEGIN
    mount := Sd.MountDev(Sd.DeviceIf, err);
    IF mount # 0 THEN RETURN -1 END;
    handle := Sd.Open(name, Sd.OpenRead, err);
    IF handle < 0 THEN RETURN -2 END;
    total := 0;
    ok := TRUE;
    WHILE ok DO
      IF total >= MaxSrc THEN
        ok := FALSE
      ELSE
        chunk := 512;
        IF total + chunk > MaxSrc THEN chunk := MaxSrc - total END;
        n := Sd.Read(handle, SYSTEM.ADR(tmp), chunk, err);
        IF n < 0 THEN
          total := -3;
          ok := FALSE
        ELSIF n = 0 THEN
          ok := FALSE
        ELSE
          i := 0;
          WHILE i < n DO
            idx := (total + i) DIV 2;
            IF idx * 2 = total + i THEN
              buf[idx] := ORD(tmp[i])
            ELSE
              buf[idx] := buf[idx] + ORD(tmp[i]) * 256
            END;
            i := i + 1
          END;
          total := total + n
        END
      END
    END;
    err := Sd.Close(handle, err);
    IF total < 0 THEN
      len := 0;
      RETURN total
    END;
    len := total;
    RETURN total
  END Load;

END Source.
