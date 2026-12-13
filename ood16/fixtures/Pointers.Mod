MODULE Pointers;
  TYPE Node = POINTER TO RECORD x, y: INTEGER END;
  VAR a, b, d: Node; r: INTEGER;
BEGIN
  NEW(a);
  NEW(b);
  a.x := 3;
  b.x := 7;
  r := a.x + b.x;
  d := NIL;
  IF d = NIL THEN r := r + 100 END
END Pointers.
