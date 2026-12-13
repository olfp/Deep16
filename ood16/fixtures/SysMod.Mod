MODULE SysMod;
  IMPORT SYSTEM, Rt;
  VAR a: SYSTEM.ADDRESS; v, w, sp: INTEGER;
BEGIN
  v := 42;
  w := 0;
  a := SYSTEM.ADR(v);
  SYSTEM.GET(a, w);
  SYSTEM.PUT(a, 100);
  w := w + SYSTEM.LSH(1, 3);
  sp := Rt.SP()
END SysMod.
