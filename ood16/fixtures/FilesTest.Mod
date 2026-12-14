MODULE FilesTest;
  IMPORT Bdos;
  VAR w, r, id: INTEGER;
BEGIN
  w := Bdos.Call4(25, 200H, 1234H, id);   (* gfx-write: R1 = offset, R4 = value *)
  r := Bdos.Call(24, 200H, id)             (* gfx-read: R0 = value *)
END FilesTest.
