MODULE Records;
  TYPE P = RECORD x, y: INTEGER END;
  VAR p: P; r: INTEGER;
BEGIN
  p.x := 3; p.y := 4;
  r := p.x + p.y
END Records.
