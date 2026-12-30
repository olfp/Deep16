MODULE Source;
(* Load a .Mod text file from the internal FAT12 volume into a one-cell-per-
   character buffer.  The M4 compiler reads the same IF: files Ted edits.
   The buffer stays private: OPV16 does not relocate imported variables, so
   other modules reach it through CharAt/Length. *)

  IMPORT SYSTEM, Sd;

  CONST
    MaxSrc = 20480;

  VAR
    buf: ARRAY MaxSrc OF CHAR;
    len: INTEGER;

  PROCEDURE Length*(): INTEGER;
  BEGIN
    RETURN len
  END Length;

  PROCEDURE CharAt*(i: INTEGER): CHAR;
  BEGIN
    IF i >= 0 THEN
      IF i < len THEN RETURN buf[i] END
    END;
    RETURN 0X
  END CharAt;

  PROCEDURE Load*(name: ARRAY OF CHAR): INTEGER;
    VAR
      err, mount, handle, n, total, chunk: INTEGER;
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
        n := Sd.Read(handle, SYSTEM.ADR(buf) + total, chunk, err);
        IF n < 0 THEN
          total := -3;
          ok := FALSE
        ELSIF n = 0 THEN
          ok := FALSE
        ELSE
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
