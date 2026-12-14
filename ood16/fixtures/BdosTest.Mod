MODULE BdosTest;
  IMPORT Bdos;
  VAR version, id: INTEGER;
BEGIN
  version := Bdos.Call(0, 0, id)   (* fn 0: R0 = 1, R1 = 0x4244 *)
END BdosTest.
