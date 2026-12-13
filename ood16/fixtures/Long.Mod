MODULE Long;
  VAR i, r: INTEGER; l, x: LONGINT;
BEGIN
  i := 7;
  l := 30000;
  x := l + l;
  x := x + l;
  IF x > l THEN r := 1 ELSE r := 2 END;
  i := i + 1
END Long.
