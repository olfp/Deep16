MODULE Calls;
  VAR r: INTEGER;
  PROCEDURE Add(a, b: INTEGER): INTEGER;
  BEGIN
    RETURN a + b
  END Add;
  PROCEDURE Twice(x: INTEGER): INTEGER;
  BEGIN
    RETURN Add(x, x)
  END Twice;
BEGIN
  r := Twice(3)
END Calls.
