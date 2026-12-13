MODULE HeapRun;
  TYPE Big = POINTER TO RECORD pad: ARRAY 200 OF INTEGER END;
  VAR p: Big; i: INTEGER;
BEGIN
  i := 0;
  WHILE i < 400 DO
    NEW(p);
    i := i + 1
  END
END HeapRun.
