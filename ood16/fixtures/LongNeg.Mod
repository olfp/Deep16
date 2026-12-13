MODULE LongNeg;
  VAR a, b: LONGINT; r: INTEGER;
BEGIN
  a := -1;
  b := 1;
  IF a < b THEN r := 1 ELSE r := 2 END;
  b := a + 1;
  IF b = 0 THEN r := r + 10 END
END LongNeg.
