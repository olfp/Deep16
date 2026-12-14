MODULE StringsTest;
  IMPORT SYSTEM, Strings;
  TYPE Name = RECORD s: ARRAY 8 OF CHAR END;
  VAR a, b: Name; la, same, diff: INTEGER;
BEGIN
  a.s[0] := "H"; a.s[1] := "I"; a.s[2] := 0X;
  b.s[0] := 0X;
  la := Strings.Length(SYSTEM.ADR(a.s));
  Strings.Copy(SYSTEM.ADR(a.s), SYSTEM.ADR(b.s));
  same := Strings.Compare(SYSTEM.ADR(a.s), SYSTEM.ADR(b.s));
  b.s[1] := "A";
  diff := Strings.Compare(SYSTEM.ADR(a.s), SYSTEM.ADR(b.s))
END StringsTest.
