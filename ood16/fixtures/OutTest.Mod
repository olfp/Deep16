MODULE OutTest;
  IMPORT Out;
  VAR s: ARRAY 8 OF CHAR;
BEGIN
  s[0] := "h"; s[1] := "i"; s[2] := 0X;
  Out.String(s);
  Out.Char(" ");
  Out.Int(0, 0);
  Out.Char(" ");
  Out.Int(42, 5);
  Out.Char(" ");
  Out.Int(-7, 4);
  Out.Char(" ");
  Out.Int(-32768, 7);
  Out.Ln;
  Out.String("literal")
END OutTest.
