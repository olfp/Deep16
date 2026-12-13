MODULE StackProbe;
  IMPORT SYSTEM, Rt;
  VAR a: SYSTEM.ADDRESS; v, sp: INTEGER;
  PROCEDURE Probe(): INTEGER;
    VAR local: INTEGER;
  BEGIN
    local := 1234;
    a := SYSTEM.ADR(local);
    RETURN Rt.StackGet(SYSTEM.VAL(INTEGER, a))
  END Probe;
BEGIN
  v := Probe();
  sp := Rt.SP()
END StackProbe.
