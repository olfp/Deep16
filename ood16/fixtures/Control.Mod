MODULE Control;
  VAR i, s: INTEGER;
BEGIN
  i := 0; s := 0;
  WHILE i < 5 DO
    s := s + i;
    i := i + 1
  END;
  IF s = 10 THEN i := 1 ELSE i := 2 END
END Control.
