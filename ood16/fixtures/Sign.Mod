MODULE Sign;
  VAR a, b, r1, r2, r3: INTEGER;
  VAR t: BOOLEAN;
BEGIN
  a := -5; b := 3;
  IF a < b THEN r1 := 1 ELSE r1 := 2 END;
  IF b < a THEN r2 := 1 ELSE r2 := 2 END;
  t := ~(a > b);
  IF t THEN r3 := 7 ELSE r3 := 9 END
END Sign.
