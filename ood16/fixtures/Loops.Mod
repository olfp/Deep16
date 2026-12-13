MODULE Loops;
  VAR i, s: INTEGER;
BEGIN
  i := 0; s := 0;
  REPEAT
    s := s + 1; i := i + 1
  UNTIL i >= 3;
  LOOP
    i := i + 1;
    IF i > 5 THEN EXIT END
  END
END Loops.
