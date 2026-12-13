MODULE VarPar;
  VAR v: INTEGER;
  PROCEDURE Bump(VAR x: INTEGER);
  BEGIN
    x := x + 1
  END Bump;
BEGIN
  v := 41;
  Bump(v)
END VarPar.
