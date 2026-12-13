MODULE Arrays;
  TYPE Big = RECORD tags: ARRAY 20 OF INTEGER; n: INTEGER END;
  VAR a: ARRAY 5 OF INTEGER; i, s: INTEGER; big: Big;
BEGIN
  i := 0;
  WHILE i < 5 DO a[i] := i * i; i := i + 1 END;
  s := a[2] + a[4];
  big.n := 9;
  s := s + big.n
END Arrays.
