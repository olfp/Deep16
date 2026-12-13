MODULE Locals;
  VAR r: INTEGER;
  PROCEDURE Sum(n: INTEGER): INTEGER;
    VAR i, s: INTEGER;
  BEGIN
    i := 1; s := 0;
    WHILE i <= n DO s := s + i; i := i + 1 END;
    RETURN s
  END Sum;
BEGIN
  r := Sum(4)
END Locals.
